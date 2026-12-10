"""Read-only project indexing. Outputs are restricted to web/public/generated and web/docs.

This is a lexical index, not a SystemVerilog elaborator. Balanced delimiters retain
parameterized instances and named bindings; preprocessor/generate alternatives stay
explicitly conditional. Curated architectural facts are maintained in src/data/catalog.ts.
"""
from pathlib import Path
import ast
import hashlib
import json
import re
import sys
import zipfile
import xml.etree.ElementTree as ET
from datetime import datetime, timezone

WEB = Path(__file__).resolve().parents[1]
ROOT = WEB.parent
PROJECT = ROOT / 'graduation_project'
OUT = WEB / 'public/generated'
TEXT_EXTS = {'.sv', '.svh', '.py', '.tcl', '.xdc', '.md', '.do', '.ps1', '.cpp'}

def read(p):
    return p.read_text(encoding='utf-8-sig', errors='replace')

def digest(p):
    h = hashlib.sha256()
    with p.open('rb') as f:
        for b in iter(lambda: f.read(1024*1024), b''):
            h.update(b)
    return h.hexdigest()

def save(name, data):
    target=OUT/name
    temporary=target.with_suffix(target.suffix+'.tmp')
    temporary.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding='utf-8')
    temporary.replace(target)

def clean(s):
    # Replace comments without changing line numbers or offsets.
    return re.sub(r'//[^\n]*|/\*[\s\S]*?\*/', lambda m: ''.join('\n' if c == '\n' else ' ' for c in m[0]), s)

def balanced(s, start):
    assert s[start] == '('
    n = 0
    quoted = False
    for i in range(start, len(s)):
        if s[i] == '"' and (i == 0 or s[i-1] != '\\'):
            quoted = not quoted
        if quoted:
            continue
        if s[i] == '(':
            n += 1
        elif s[i] == ')':
            n -= 1
            if not n:
                return s[start+1:i], i+1
    raise ValueError('Unbalanced parentheses')

def split_fields(s):
    out, start, depth = [], 0, 0
    for i, c in enumerate(s):
        if c in '([{': depth += 1
        if c in ')]}': depth -= 1
        if c == ',' and depth == 0:
            out.append((s[start:i], start)); start = i+1
    out.append((s[start:], start))
    return out

def line(s, offset):
    return s.count('\n', 0, offset) + 1

def preprocess(s, initial):
    """Mask inactive preprocessor branches, preserving original offsets/lines.

    This only resolves local ifdef/ifndef/elsif/else/endif, never generate or
    parameter elaboration. Multiple named configurations are indexed separately.
    """
    symbols=set(initial);stack=[];active=True;out=[]
    for row in s.splitlines(keepends=True):
        directive=re.match(r'\s*`(ifdef|ifndef|elsif|else|endif|define|undef)\b\s*(\w+)?',row)
        if directive:
            cmd,key=directive.groups()
            if cmd in {'ifdef','ifndef'}:
                condition=key in symbols
                if cmd=='ifndef':condition=not condition
                stack.append([active,condition]);active=active and condition
            elif cmd=='elsif' and stack:
                parent,seen=stack[-1];condition=key in symbols
                active=parent and not seen and condition;stack[-1][1]=seen or condition
            elif cmd=='else' and stack:
                parent,seen=stack[-1];active=parent and not seen;stack[-1][1]=True
            elif cmd=='endif' and stack:active=stack.pop()[0]
            elif cmd=='define' and active:symbols.add(key)
            elif cmd=='undef' and active:symbols.discard(key)
            out.append(''.join('\n' if c=='\n' else ' ' for c in row))
        else:out.append(row if active else ''.join('\n' if c=='\n' else ' ' for c in row))
    return ''.join(out)

def docx_text(p):
    ns={'w':'http://schemas.openxmlformats.org/wordprocessingml/2006/main'}
    with zipfile.ZipFile(p) as z:
        doc=ET.fromstring(z.read('word/document.xml'))
    return '\n'.join(''.join(t.text or '' for t in para.findall('.//w:t',ns)) for para in doc.findall('.//w:p',ns))

def scan_sv(path, raw):
    s = clean(raw)
    modules = []
    for match in re.finditer(r'\bmodule\s+(\w+)\s*', s):
        name = match[1]; pos = match.end(); params = ''
        if s[pos:pos+1] == '#':
            start = s.index('(', pos)
            params, pos = balanced(s, start)
            while pos < len(s) and s[pos].isspace(): pos += 1
        ports = ''
        if s[pos:pos+1] == '(':
            ports, end = balanced(s, pos)
        else:
            end = pos
        body_end = s.find('endmodule', end)
        body = s[end:body_end] if body_end >= 0 else s[end:]
        port_info, inherited = [], ('input', '', 'logic')
        for field, off in split_fields(ports):
            f = field.strip()
            if not f: continue
            direction = re.search(r'\b(input|output|inout)\b', f)
            width = re.search(r'\[[^\]]+\]', f)
            if direction:
                inherited = (direction[1], width[0] if width else '1', 'signed' if re.search(r'\bsigned\b', f) else 'logic')
            decl = re.sub(r'\[[^\]]+\]', '', f).split('=')[0]
            words = re.findall(r'\b\w+\b', decl)
            if words:
                pn = words[-1]
                at = s.find(pn, pos+1+off)
                port_info.append({'name': pn, 'direction': inherited[0], 'width': inherited[1], 'type': inherited[2], 'line': line(s, at), 'group': 'clock/reset' if re.search(r'clk|reset|rst',pn) else 'handshake' if re.search(r'valid|ready|req|ack|gnt|done',pn) else 'bus' if 'axi' in pn else 'data/control'})
        parameters=[]
        for field, off in split_fields(params):
            pm = re.search(r'(\w+)\s*=\s*([\s\S]+)', field)
            if pm: parameters.append({'name':pm[1], 'default':pm[2].strip(), 'line':line(s, match.start())})
        states = []
        for em in re.finditer(r'typedef\s+enum[^{}]*\{([^}]+)\}', body):
            for st, _ in split_fields(em[1]):
                sn = st.strip().split('=')[0].strip()
                if sn: states.append(sn)
        states += [m[1] for m in re.finditer(r'localparam(?:\s+\w+|\s*\[[^\]]+\])*\s+(S_\w+)\s*=', body)]
        transitions=[]
        for tm in re.finditer(r'\b(?:tstate|state|st|rstate|wstate)\s*<=\s*(\w+)', body):
            if tm[1] in states:
                p=end+tm.start(); transitions.append({'to':tm[1], 'line':line(s,p), 'context':raw.splitlines()[max(0,line(s,p)-4):line(s,p)+1]})
        clocks = sorted(set(re.findall(r'(?:pos|neg)edge\s+(\w+)', body)))
        modules.append({'id':name,'name':name,'sourcePath':path,'line':line(s, match.start()),'endLine':line(s,body_end) if body_end>=0 else len(s.splitlines()), 'parameters':parameters,'ports':port_info,'states':list(dict.fromkeys(states)),'transitions':transitions,'clockDomains':clocks,'instances':[], 'description':'','testbenches':[], 'parentInstances':[], 'implementationStatus':'当前源码；综合与配置需结合构建脚本', 'evidence':{'path':path,'line':line(s,match.start())}})
    return modules

def main():
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT/'sources').mkdir(exist_ok=True)
    (WEB/'docs').mkdir(exist_ok=True)
    original_files=sorted([p for p in PROJECT.rglob('*') if p.is_file()] + list(ROOT.glob('*.md')))
    files = sorted(original_files + list((WEB/'docs').glob('*.md')) + ([WEB/'README.md'] if (WEB/'README.md').exists() else []))
    # Immutable baseline created before any application work. Never reset it on refresh.
    baseline_path = WEB/'docs/original-hashes.json'
    baseline = {p.relative_to(ROOT).as_posix(): digest(p) for p in files}
    if not baseline_path.exists():
        baseline_path.write_text(json.dumps({p.relative_to(ROOT).as_posix():baseline[p.relative_to(ROOT).as_posix()] for p in original_files},ensure_ascii=False,indent=2),encoding='utf-8')
    inventory=[]; modules=[]; sources={}; funcs=[]; docs=[]
    for p in files:
        rel=p.relative_to(ROOT).as_posix(); size=p.stat().st_size
        item={'path':rel,'name':p.name,'size':size,'extension':p.suffix.lower(),'sha256':baseline[rel]}
        if p.suffix.lower()=='.docx':
            try:
                raw=docx_text(p);key=hashlib.sha256(rel.encode()).hexdigest()[:20]+'.json'
                save('sources/'+key,{'path':rel,'text':'[Word 文档文本提取：仅正文段落与表格文本，不含图片/页布局]\n\n'+raw,'sha256':baseline[rel]})
                item['snapshot']='sources/'+key;item['lines']=len(raw.splitlines());item['extraction']='Word OOXML text only';sources[rel]=item
            except (KeyError,zipfile.BadZipFile,ET.ParseError):item['parseWarning']='Word 文本提取失败'
        if p.suffix.lower() in TEXT_EXTS or (p.suffix=='.json' and p.name in {'manifest.json','windows.json'}):
            raw=read(p); key=hashlib.sha256(rel.encode()).hexdigest()[:20]+'.json'
            save('sources/'+key,{'path':rel,'text':raw,'sha256':baseline[rel]})
            item['snapshot']='sources/'+key; sources[rel]=item
            item['lines']=len(raw.splitlines())
            if p.suffix=='.sv' and '/rtl/' in rel:
                modules += scan_sv(rel, raw)
            if p.suffix=='.py':
                try:
                    tree=ast.parse(raw)
                    for node in ast.walk(tree):
                        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
                            calls=sorted(set(ast.unparse(c.func) for c in ast.walk(node) if isinstance(c,ast.Call)))
                            funcs.append({'id':rel+'::'+node.name,'name':node.name,'path':rel,'line':node.lineno,'endLine':node.end_lineno,'signature':ast.unparse(node.args),'calls':calls,'description':ast.get_docstring(node) or ''})
                except SyntaxError: item['parseWarning']='Python AST 无法解析；可读源码'
            if p.suffix=='.md': docs.append(item)
        inventory.append(item)
    names={m['name'] for m in modules}
    # Scan known module types only; balanced parameters and named port maps.
    for mod in modules:
        raw=read(ROOT/mod['sourcePath'])
        start=sum(len(x) for x in raw.splitlines(keepends=True)[:mod['line']-1])
        end=sum(len(x) for x in raw.splitlines(keepends=True)[:mod['endLine']])
        configurations={'default':set(),'serial':{'USE_MUX_SERIAL'},'native_sim':{'NATIVE_SIM'},'native_sim_real_dm':{'NATIVE_SIM','USE_REAL_DM'}}
        for configuration,defines in configurations.items():
            s=preprocess(clean(raw),defines)
            for match in re.finditer(r'\b('+ '|'.join(sorted(names,key=len,reverse=True))+r')\s*(#\s*\(|\w+\s*\()',s[start:end]):
                at=start+match.start()
                if line(s,at)==mod['line']:continue
                pos=start+match.start()+len(match[1]); override=''
                while s[pos].isspace():pos+=1
                try:
                    if s[pos]=='#':
                        override,pos=balanced(s,s.index('(',pos))
                        while s[pos].isspace():pos+=1
                    nm=re.match(r'(\w+)\s*\(',s[pos:])
                    if not nm:continue
                    existing=next((i for i in mod['instances'] if i['module']==match[1] and i['name']==nm[1] and i['line']==line(s,at)),None)
                    if existing:
                        existing['configurations'].append(configuration);continue
                    bindings,after=balanced(s,pos+nm.end()-1)
                    connects=[]
                    for field,_ in split_fields(bindings):
                        bm=re.match(r'\s*\.(\w+)\s*\(([\s\S]*)\)\s*$',field)
                        if bm:connects.append({'port':bm[1],'signal':bm[2].strip()})
                    instance={'module':match[1],'name':nm[1],'line':line(s,at),'parameters':override.strip(),'connections':connects,'context':'\n'.join(raw.splitlines()[max(0,line(s,at)-14):line(s,at)]),'conditional':True,'configurations':[configuration],'status':'词法实例；指定宏配置，不展开 generate/参数，非网表'}
                    mod['instances'].append(instance)
                except (ValueError,IndexError):pass
        mod['clockDomains']=[v for v in mod['clockDomains'] if not re.search('reset|rst',v)]
        for child in mod['instances']:
            target=next((m for m in modules if m['name']==child['module']),None)
            if target:target['parentInstances'].append({'module':mod['id'],'instance':child['name'],'path':mod['sourcePath'],'line':child['line']})
    tbs=[]
    for p in sorted((PROJECT/'sim').glob('tb*.sv')):
        raw=read(p); s=clean(raw); rel=p.relative_to(ROOT).as_posix()
        dut=[]
        for mod in modules:
            if re.search(r'\b'+mod['name']+r'\s*(?:#|\w+\s*\()',s):
                dut.append(mod['id']); mod['testbenches'].append(rel)
        checks=[{'line':i,'text':v.strip()[:250]} for i,v in enumerate(raw.splitlines(),1) if re.search(r'\$fatal|\$error|assert\s*\(|PASS|FAIL|mismatch|compare|\$readmem|\$fopen',v,re.I)]
        runners=[]
        for q in (PROJECT/'sim').glob('*.do'):
            if p.stem in read(q):runners.append(q.relative_to(ROOT).as_posix())
        for q in (PROJECT/'scripts').glob('*.tcl'):
            if p.stem in read(q):runners.append(q.relative_to(ROOT).as_posix())
        tbs.append({'id':p.stem,'path':rel,'dut':dut,'checks':checks,'runners':runners,'status':'本次未运行 RTL 仿真','tool':'ModelSim / Questa 或 Vivado XSim（以入口为准）','header':'\n'.join(raw.splitlines()[:16])})
    defs=read(PROJECT/'rtl/efhi_preprocess_defs.svh'); ctrl=clean(read(PROJECT/'rtl/ctrl_regs_axi_lite.sv'))
    registers=[]
    write_part=ctrl[ctrl.find('case (wr_addr)'):ctrl.find('endcase',ctrl.find('case (wr_addr)'))]
    read_part=ctrl[ctrl.find('case (rd_addr_q)'):ctrl.find('endcase',ctrl.find('case (rd_addr_q)'))]
    for i,v in enumerate(defs.splitlines(),1):
        rm=re.match(r"\s*`define\s+(REG_\w+)\s+12'h([0-9A-Fa-f]+)\s*(?://\s*(.*))?",v)
        if rm:
            write=bool(re.search(r'`'+rm[1]+r'\s*:',write_part))
            read_match=re.search(r'`'+rm[1]+r'\s*:',read_part)
            registers.append({'name':rm[1],'offset':'0x'+rm[2].upper().zfill(3),'description':rm[3] or '详见读写解码源码','access':'W1C' if rm[1]=='REG_IRQ_STATUS' else 'RW' if write and read_match else 'WO' if write else 'RO' if read_match else '保留/写忽略','path':'graduation_project/rtl/efhi_preprocess_defs.svh','line':i,'decodePath':'graduation_project/rtl/ctrl_regs_axi_lite.sv','decodeLine':line(ctrl,ctrl.find('`'+rm[1]+':')) if '`'+rm[1]+':' in ctrl else None})
    manifests=[]
    for p in sorted((PROJECT/'test_data').rglob('manifest.json')):
        try:manifests.append({'path':p.relative_to(ROOT).as_posix(),'data':json.loads(read(p))})
        except ValueError:pass
    project={'name':'EventHDR-FPGA Explorer','generatedAt':datetime.now(timezone.utc).isoformat(),'root':'graduation_project','fileCount':len(original_files),'indexedFiles':len(files),'rtlCount':len(modules),'testbenchCount':len(tbs),'functionsCount':len(funcs),'snapshotPolicy':'白名单工程文本按需加载，不复制大型原始二进制','elaboration':'词法提取 + 人工核对顶层路由；未运行 Vivado 展开','issues':[{'title':'没有 Git 元数据','detail':'当前路径无法 git status；使用 SHA256 基线检查只读原工程。'},{'title':'gen_golden_real.py 为空','detail':'真实数据生成入口未随资料包交付；不可视为可运行脚本。'},{'title':'sw/ 与 ip_repo/ 为空','detail':'PS 应用和已打包 IP 不在当前交付中。'},{'title':'旧文档与实现有差异','detail':'旧版 30 FPS / PS resize / B=16 / HPM0_LPD 被后续 v2、B=28 和 HPM0_FPD 实现取代。'},{'title':'完整 BD 数据验证受限','detail':'2026-11-02 交接记录指出 PS VIP 数据注入受限、上板 ACCEPTED=0 尚未定位。本次未重跑硬件验证。'},{'title':'CLEAR_CTRL 注释超出解码实现','detail':'宏注释含手动/双面清零 bit1/2，当前 ctrl_regs 写解码只接收 bit0。'}]}
    project['issues'].append({'title':'构建脚本仍引用旧布局','detail':'package_ip.tcl 假设 rtl/rtl 与未交付的 Verilog wrapper；增量脚本依赖既有 fpga/vivado_proj_t22 等目录。尚不能直接重建最新 BD/bitstream。'})
    project['issues'].append({'title':'Python 与 RTL 的饱和时序不同','detail':'Python 在 int64 中累加后最终 clip；RTL 每次更新 sat_add32。溢出后反向贡献时可能不等价。'})
    save('project.json',project);save('source-index.json',inventory);save('modules.json',modules);save('functions.json',funcs);save('registers.json',registers);save('testbenches.json',tbs);save('datasets.json',manifests)
    save('instances.json',[{'parent':m['id'],**i} for m in modules for i in m['instances']])
    connections=[]
    for parent in modules:
        nets={}
        for inst in parent['instances']:
            child=next((m for m in modules if m['id']==inst['module']),None)
            if not child:continue
            for binding in inst['connections']:
                signal=binding['signal']
                if not re.fullmatch(r'[a-zA-Z_]\w*',signal):continue
                port=next((p for p in child['ports'] if p['name']==binding['port']),None)
                if port:nets.setdefault(signal,[]).append({'instance':inst['name'],'module':child['id'],'port':port['name'],'direction':port['direction'],'line':inst['line'],'configurations':inst['configurations']})
        for signal,bindings in nets.items():
            for writer in [b for b in bindings if b['direction']=='output']:
                for reader in [b for b in bindings if b['direction']=='input']:
                    configs=sorted(set(writer['configurations'])&set(reader['configurations']))
                    if configs:connections.append({'parent':parent['id'],'signal':signal,'source':writer,'target':reader,'configurations':configs,'status':'同名简单信号的词法端口绑定；非展开网表，未包含顶层 assign/切片/组合表达式'})
    save('connections.json',connections)
    save('state-machines.json',[{'module':m['id'],'states':m['states'],'transitions':m['transitions']} for m in modules if m['states']])
    save('documents.json',docs)
    print(f'Indexed {len(files)} files, {len(modules)} RTL modules, {len(tbs)} testbenches, {len(funcs)} Python functions. Original sources read only.')

if __name__=='__main__':
    sys.stdout.reconfigure(encoding='utf-8');main()
