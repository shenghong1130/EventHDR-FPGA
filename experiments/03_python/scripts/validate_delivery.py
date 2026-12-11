"""Validate protected files, reproduced byte contracts, links, snippets and baseline."""
import ast
import hashlib
import json
from pathlib import Path
import re
import sys
import unicodedata
from urllib.parse import unquote
import numpy as np

sys.dont_write_bytecode=True
ROOT=Path(__file__).resolve().parents[3]
BASE=ROOT/'experiments/03_python'
sys.path.insert(0,str(ROOT/'graduation_project/model'))
import event2d_io as eio
import preprocess_ref as ref
from reproduce import compare

def sha(p):
    with p.open('rb') as f: return hashlib.file_digest(f,'sha256').hexdigest()
def save(path,obj):
    path.write_text(json.dumps(obj,ensure_ascii=False,indent=2),encoding='utf-8')
def files_under(root):
    for p in root.rglob('*'):
        if p.is_file() and not any(n in p.parts for n in ['node_modules','dist','.vite','test-results','playwright-report','.git']):
            yield p
def blocks(text):
    result=[]; fence=None; lang=''; buf=[]
    for line in text.splitlines():
        match=re.match(r'^\s*(' + chr(96)+r'{3,}|~{3,})(.*)$',line)
        if match:
            if fence is None:
                fence=match[1]; lang=match[2].strip(); buf=[]
            elif match[1][0]==fence[0] and len(match[1])>=len(fence):
                result.append((lang,'\n'.join(buf))); fence=None
            else: buf.append(line)
        elif fence is not None: buf.append(line)
    return result,fence
def outside(text):
    active=None; out=[]
    for line in text.splitlines():
        m=re.match(r'^\s*('+chr(96)+r'{3,}|~{3,})(.*)$',line)
        if m:
            if active is None: active=m[1]
            elif m[1][0]==active[0] and len(m[1])>=len(active): active=None
        elif active is None: out.append(line)
    return '\n'.join(out)
def anchor(s):
    s=s.strip().lower().replace(chr(96),'')
    return ''.join(c for c in s if c.isalnum() or c in ['_','-',' ']).replace(' ','-')

def main():
    previous=json.loads((BASE/'logs/protection_before.json').read_text(encoding='utf-8'))
    protection={}
    for group,old in previous.items():
        missing=[p for p in old if not (ROOT/p).exists()]
        changed=[p for p,h in old.items() if (ROOT/p).exists() and sha(ROOT/p)!=h]
        current={p.relative_to(ROOT).as_posix() for p in files_under(ROOT/group)}
        protection[group]={'before_count':len(old),'current_count':len(current),'changed_existing_files':changed,
                           'missing_since_snapshot':missing,'new_files':sorted(current-set(old))}
    result={'protected':protection,'notes':[],'python_scripts':[],'output_contracts':[]}
    paths=[next(ROOT.glob(f'{n:02d}_*.md')) for n in range(1,4)]
    allanchors={p.name:{anchor(x) for x in re.findall(r'^#{1,6}\s+(.+)$',outside(p.read_text(encoding='utf-8')),re.M)} for p in paths}
    # Write baseline only for outputs actually bound to known inputs/configurations.
    baseline={'description':'Software baseline, not RTL sign-off. Original files remain unchanged.','cases':[]}
    for tag,src,t0,T,count,matched in [
        ('synth','graduation_project/test_data/out_golden/events_event2d.bin',0,10000,200000,True),
        ('gold_4k','graduation_project/test_data/gold_4k/events_event2d.bin',2786335,10000,649764,True),
        ('case2_configured','experiments/03_python/outputs/case2_first97532.bin',2796335,10000,97532,True),
        ('case3_configured','experiments/03_python/outputs/case3_hot_filtered.bin',2831373,10000,354876,True),
    ]:
        directory=BASE/'outputs'/tag
        entries=[]
        for name,dt,shape in [('voxel_q12_hwc.bin','<i4',(600,800,5)),('event_int8_hwc.bin','i1',(600,800,5)),('ldr_uint8_hwc.bin','u1',(600,800,3))]:
            p=directory/name
            if not p.exists(): continue
            arr=np.fromfile(p,dtype=dt).reshape(shape)
            info={'path':p.relative_to(ROOT).as_posix(),'shape':list(shape),'dtype':dt,'layout':'HWC','bytes':p.stat().st_size,'sha256':sha(p)}
            entries.append(info); result['output_contracts'].append(info)
        config={'input':src,'input_sha256':sha(ROOT/src),'records_used':count,'t0_us':t0,'T_us':T,'roi':[240,60,800,600],
                'weight_mode':'q12','quant_mode':'tie_even','outputs':entries,'existing_golden_matched':matched}
        if tag in ['gold_4k','case2_configured','case3_configured']:
            config['aps_input']='graduation_project/test_data/gold_4k/aps_frame_0000.bin' if tag!='case3_configured' else 'graduation_project/test_data/gold_4k_c3/aps_frame_0000.bin'
            config['aps_sha256']=sha(ROOT/config['aps_input']); config['aps_stride']=11520; config['resize3x3']=True
        if tag=='case3_configured':
            config['adapter']='Software input already hot-filtered; original RTL test must use full unfiltered 649764 records and HOT_EN/HOT0.'
            config['original_input']='graduation_project/test_data/gold_4k_c3/events_event2d.bin'
            config['rtl_config']={'REC_COUNT':649764,'FLAGS':'0x66','EXP_END':2853339,'FRAME_SPAN':33931,'HOT_EN':1,'HOT0':'0x005F0041'}
        if tag=='case2_configured':
            config['rtl_config']={'REC_COUNT':97532,'FLAGS':'0x26','WINDOW_END':2806335,'HOT_EN':0}
        baseline['cases'].append({'name':tag,**config})
    save(BASE/'outputs/baseline_04.json',baseline)
    # Verify actual generated case2 CLI files, not just direct function probe.
    c2=BASE/'outputs/case2_configured'; old=ROOT/'graduation_project/test_data/out_golden_real/frame_w1'
    result['case2_cli_comparison']={}
    for nm,dt in [('voxel_q12_hwc.bin','<i4'),('event_int8_hwc.bin','i1')]:
        result['case2_cli_comparison'][nm]=compare(np.fromfile(c2/nm,dt).reshape(600,800,5),np.fromfile(old/nm,dt).reshape(600,800,5))
    result['quant_boundary_examples']=[]
    for label,values in [('int32_min',[-2147483648,2147483647,-1,0,1]),('half_ties',[8192,-8192,4096,-4096,0]),('zero',[0,0])]:
        v=np.asarray(values,dtype=np.int32)
        for mode in ['tie_even','legacy']:
            q,m=ref.quantize_int8(v,mode)
            result['quant_boundary_examples'].append({'case':label,'input':values,'mode':mode,'absmax':m,'output':q.tolist()})
    for p in paths:
        raw=p.read_bytes(); text=raw.decode('utf-8')
        bs,unclosed=blocks(text); clean=outside(text)
        errors=[]
        for _,dest in re.findall(r'!?\[([^\]]*)\]\(([^)]+)\)',clean):
            if re.match(r'^(https?:|mailto:)',dest): continue
            dest=unquote(dest.strip('<>'))
            name,_,frag=dest.partition('#')
            target=p.parent/name if name else p
            if not target.exists(): errors.append({'link':dest,'error':'missing file'})
            elif frag and target.suffix=='.md':
                targets=allanchors.get(target.name)
                if targets is None: targets={anchor(x) for x in re.findall(r'^#{1,6}\s+(.+)$',outside(target.read_text(encoding='utf-8')),re.M)}
                if frag not in targets: errors.append({'link':dest,'error':'missing anchor'})
        headings=re.findall(r'^## (.+)$',clean,re.M)
        item={'path':p.name,'bytes':len(raw),'lines':len(text.splitlines()),'utf8':True,'bom':raw.startswith(b'\xef\xbb\xbf'),
              'replacement_character':'\ufffd' in text,'unclosed_fence':unclosed,'link_errors':errors,
              'last_four_h2':headings[-4:],'mermaid_count':sum(lang=='mermaid' for lang,_ in bs)}
        row=next((line for line in text.splitlines() if '（当前章节）' in line and line.startswith('|')),None)
        item['current_roadmap_row_all_bold']=bool(row and all(c.strip().startswith('**') and c.strip().endswith('**') for c in row.strip('|').split('|')))
        result['notes'].append(item)
    for p in (BASE/'scripts').glob('*.py'):
        ast.parse(p.read_text(encoding='utf-8'),filename=str(p))
        result['python_scripts'].append({'path':p.name,'ast_parse':'PASS'})
    # Execute the self-contained loading example printed in note 03.
    note=paths[2].read_text(encoding='utf-8')
    code=next(code for lang,code in blocks(note)[0] if lang=='python' and 'ref.preprocess_one_window(rec, 0, 10000)' in code)
    scope={'__name__':'note_example'}
    exec(compile(code,str(paths[2]),'exec'),scope)
    result['note_loading_example']={'result':'PASS','voxel_shape':list(scope['vox'].shape),'absmax':scope['M'],'sat':scope['sat'],
                                    'ldr4k_shape':list(scope['ldr4k'].shape)}
    result['not_created_04_07']=[n for n in range(4,8) if not list(ROOT.glob(f'{n:02d}_*.md'))]
    result['png_files']=[{'path':p.relative_to(ROOT).as_posix(),'bytes':p.stat().st_size} for p in (BASE/'images').glob('*.png')]
    result['notes_passed']=all(
        not n['link_errors'] and not n['unclosed_fence'] and not n['replacement_character'] and n['current_roadmap_row_all_bold']
        and n['last_four_h2']==['本章总结','本章学习验收','下一阶段','参考资料'] for n in result['notes'])
    result['original_protected']=not any(protection['graduation_project'][k] for k in ['changed_existing_files','missing_since_snapshot','new_files'])
    result['web_existing_content_unchanged']=not protection['web']['changed_existing_files'] and not protection['web']['new_files']
    result['external_workspace_observation']='20 pre-existing web screenshots disappeared after the initial snapshot. This task issued no write/delete commands against web. No restoration attempted because web edits are outside scope.' if protection['web']['missing_since_snapshot'] else None
    result['passed']=result['notes_passed'] and result['original_protected'] and result['web_existing_content_unchanged'] and not protection['web']['missing_since_snapshot']
    save(BASE/'logs/validation.json',result)
    # JSON for headless Mermaid/KaTeX check, without changing web or downloading packages.
    diagrams=[]; math=[]
    for p in paths:
        text=p.read_text(encoding='utf-8')
        for i,(lang,code) in enumerate(blocks(text)[0]):
            if lang=='mermaid': diagrams.append({'file':p.name,'index':i,'code':code})
        clean=outside(text)
        for m in re.finditer(r'\$\$([\s\S]*?)\$\$|(?<!\$)\$([^\n$]+)\$(?!\$)',clean):
            math.append({'file':p.name,'code':m[1] or m[2],'display':m[1] is not None})
    save(BASE/'outputs/render_inputs.json',{'diagrams':diagrams,'math':math})
    print(json.dumps({'passed':result['passed'],'notes_passed':result['notes_passed'],'original_protected':result['original_protected'],'protected':protection,'notes':result['notes'],'diagrams':len(diagrams),'math':len(math)},ensure_ascii=False,indent=2))

if __name__=='__main__': main()
