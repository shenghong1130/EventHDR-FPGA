"""Validate source integrity and references without invoking original project scripts."""
from pathlib import Path
import hashlib,json,sys
WEB=Path(__file__).resolve().parents[1];ROOT=WEB.parent;OUT=WEB/'public/generated'
def digest(p):
    h=hashlib.sha256()
    with p.open('rb') as f:
        for b in iter(lambda:f.read(1024*1024),b''):h.update(b)
    return h.hexdigest()
def main():
    baseline=json.loads((WEB/'docs/original-hashes.json').read_text(encoding='utf-8'))
    failures=[]
    note_changes=[];protected=0
    for rel,expected in baseline.items():
        p=ROOT/rel
        changed=not p.exists() or digest(p)!=expected
        if rel.startswith('graduation_project/'):
            protected+=1
            if changed:failures.append('Original changed: '+rel)
        elif changed:note_changes.append(rel)
    for item in json.loads((OUT/'source-index.json').read_text(encoding='utf-8')):
        if not (ROOT/item['path']).is_file():failures.append('Missing: '+item['path'])
        if 'snapshot' in item and not (OUT/item['snapshot']).is_file():failures.append('Snapshot missing: '+item['path'])
    modules=json.loads((OUT/'modules.json').read_text(encoding='utf-8'));names={m['id'] for m in modules}
    for m in modules:
        for inst in m['instances']:
            if inst['module'] not in names:failures.append('Unknown instance: '+inst['module'])
        for port in m['ports']:
            if port['direction'] not in {'input','output','inout'}:failures.append('Invalid port: '+m['id'])
    report={'protectedFiles':protected,'originalProjectUnchanged':not failures,'failures':failures,'externalNoteChanges':note_changes,'notePolicy':'根目录学习笔记允许用户同步更新；网站工具仅只读，不将笔记更名/更新误报成硬件工程改写。'}
    (WEB/'docs/integrity-report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
    print('\n'.join(failures) if failures else f'PASS: {protected} graduation_project original hashes unchanged; source paths, snapshots and module references valid.')
    if note_changes:print(f'Note: {len(note_changes)} root learning-note paths changed externally during development; recorded separately.')
    return bool(failures)
if __name__=='__main__':sys.exit(main())
