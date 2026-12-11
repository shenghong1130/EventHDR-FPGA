"""Read-only reproduction of original model; outputs stay in experiments/03_python.

Run from any directory: python -B experiments/03_python/scripts/reproduce.py
Failures against shipped Golden are evidence, not overwritten baselines.
"""
from __future__ import annotations

import hashlib
import importlib.metadata
import json
import os
from pathlib import Path
import platform
import struct
import subprocess
import sys
import time

import numpy as np

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[3]
BASE = ROOT / 'experiments/03_python'
OUT = BASE / 'outputs'
LOG = BASE / 'logs'
ORIG = ROOT / 'graduation_project'
sys.path.insert(0, str(ORIG / 'model'))
import event2d_io as eio
import preprocess_ref as ref
import gen_golden_from_events as external


def save(path, obj):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(obj, ensure_ascii=False, indent=2), encoding='utf-8')


def sha(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def relative(path):
    return path.relative_to(ROOT).as_posix()


def compare(a, b):
    a, b = np.asarray(a), np.asarray(b)
    if a.shape != b.shape:
        return {'result': 'FAIL', 'shape_actual': list(a.shape), 'shape_expected': list(b.shape),
                'mismatch': None, 'max_error': None, 'first_index': None}
    mask = a != b
    differs = bool(mask.any())
    ix = tuple(np.argwhere(mask)[0]) if differs else None
    return {'result': 'FAIL' if differs else 'PASS', 'shape': list(a.shape), 'dtype': str(a.dtype),
            'elements': a.size, 'mismatch': int(mask.sum()),
            'max_error': int(np.abs(a.astype(np.int64)-b.astype(np.int64)).max()) if a.size else 0,
            'first_index': list(map(int, ix)) if ix is not None else None,
            'actual': int(a[ix]) if ix is not None else None, 'expected': int(b[ix]) if ix is not None else None}


def run(name, args):
    command = [sys.executable, '-B', *map(str, args)]
    start = time.perf_counter()
    env = {**os.environ, 'PYTHONDONTWRITEBYTECODE': '1', 'PYTHONIOENCODING': 'utf-8'}
    result = subprocess.run(command, cwd=ROOT, env=env, capture_output=True, encoding='utf-8', errors='replace')
    seconds = time.perf_counter() - start
    (LOG / f'{name}.log').write_text(result.stdout + '\nSTDERR:\n' + result.stderr, encoding='utf-8')
    item = {'name': name, 'argv': command, 'cwd': str(ROOT), 'seconds': round(seconds, 6),
            'returncode': result.returncode, 'log': relative(LOG / f'{name}.log')}
    print(name, f'{seconds:.3f}s', 'rc', result.returncode, flush=True)
    return item


def teaching_voxel(records, t0, T):
    """Independent scalar HWC implementation, final clip matches Python (not RTL overflow)."""
    v = np.zeros((600, 800, 5), np.int64)
    for row in records:
        x, y, p, t = int(row['x']), int(row['y']), int(row['p']), int(row['t'])
        if not (t0 <= t < t0+T and 240 <= x < 1040 and 60 <= y < 660):
            continue
        q, r = divmod((t-t0)*16384, T)
        u = q + int(2*r > T or (2*r == T and q % 2 == 1))
        c, wr = divmod(u, 4096)
        for k, w in [(c, 4096-wr), (c+1, wr)]:
            if k < 5:
                v[y-60, x-240, k] += (1 if p > 0 else -1)*w
    return np.clip(v, -(2**31), 2**31-1).astype(np.int32)


def teaching_quant(v):
    """Independent scalar quantizer using exact integer ratios, global absmax."""
    m = max(abs(int(v.min())), abs(int(v.max()))) if v.size else 0
    out = np.zeros(v.shape, np.int8)
    if not m:
        return out
    for idx in zip(*np.nonzero(v)):
        a = int(v[idx])*127
        q, r = divmod(abs(a), m)
        q += int(2*r > m or (2*r == m and q % 2 == 1))
        out[idx] = max(-128, min(127, (-q if a < 0 else q)))
    return out


def main():
    for p in [OUT, LOG, BASE/'images']:
        p.mkdir(parents=True, exist_ok=True)
    begin = time.perf_counter()
    result = {'environment': {'python': sys.version, 'executable': sys.executable,
                             'platform': platform.platform(), 'dependencies': {}}, 'commands': []}
    for name in ['numpy', 'matplotlib', 'Pillow', 'opencv-python']:
        try:
            result['environment']['dependencies'][name] = importlib.metadata.version(name)
        except importlib.metadata.PackageNotFoundError:
            result['environment']['dependencies'][name] = 'not installed'
    for name, args in [
        ('regression', ['graduation_project/model/regression.py']),
        ('window_slicer', ['graduation_project/model/window_slicer.py', '--selftest']),
        ('generator_self_check', ['graduation_project/model/gen_golden_from_events.py', '--self-check']),
        ('synth_cli', ['graduation_project/model/gen_golden.py', '--out', relative(OUT/'synth'), '--n', '200000', '--seed', '0', '--T-us', '10000']),
        ('synth_repeat', ['graduation_project/model/gen_golden.py', '--out', relative(OUT/'synth_repeat'), '--n', '200000', '--seed', '0', '--T-us', '10000']),
        ('demo_check', ['graduation_project/model/gen_golden.py', '--out', relative(OUT/'demo_probe'), '--n', '16', '--check-demo']),
        ('small_generator', ['graduation_project/tools/gen_evt_small.py', relative(OUT/'evt_small_512.bin'), '512']),
    ]:
        result['commands'].append(run(name, args))
    result['determinism'] = {p.name: {'same_sha256': sha(p)==sha(OUT/'synth_repeat'/p.name), 'sha256': sha(p)}
                             for p in (OUT/'synth').iterdir() if p.is_file()}
    result['cases'] = []
    dirs = [ORIG/'test_data'/s for s in ['out_golden','out_golden_small','gold_4k','gold_4k_c3']]
    dirs += sorted((ORIG/'test_data/out_golden_real').glob('frame*'))
    for src in dirs:
        if not src.is_dir():
            continue
        tag = src.name
        data = eio.read_records(str(src/'events_event2d.bin'))
        x,y,p,t = eio.unpack_records(data)
        manifest = json.loads((src/'manifest.json').read_text(encoding='utf-8')) if (src/'manifest.json').exists() else {}
        t0 = int(manifest.get('window',{}).get('t0_us', manifest.get('stats',{}).get('t0_us', int(t.min()))))
        T = int(manifest.get('window',{}).get('T_us',manifest.get('stats',{}).get('T_us',10000)))
        dest = OUT/tag if tag != 'out_golden' else OUT/'from_existing_synth'
        args = ['graduation_project/model/gen_golden_from_events.py', '--events', relative(src/'events_event2d.bin'),
                '--out', relative(dest), '--t0', str(t0), '--T-us', str(T)]
        aps = src/'aps_frame_0000.bin'
        # CLI assumes 4K; the original function also accepts aps_wh for 720p inputs.
        if aps.exists() and aps.stat().st_size == 24883200:
            args += ['--aps-bgr',relative(aps),'--resize3x3']
        cmd = run('case_'+tag,args)
        result['commands'].append(cmd)
        m = json.loads((dest/'manifest.json').read_text(encoding='utf-8'))
        time_keep = (t >= t0)&(t < t0+T)
        roi_keep = eio.roi_mask(x,y)
        item = {'tag':tag,'source':relative(src),'output':relative(dest),'t0':t0,'T_us':T,
                'records':len(data),'event_bytes':data.nbytes,'time_kept':int(time_keep.sum()),
                'roi_only':int(roi_keep.sum()),'accepted':int((time_keep&roi_keep).sum()),
                't_min':int(t.min()),'t_max':int(t.max()),'ordered':eio.check_ordered(t),
                'x_range':[int(x.min()),int(x.max())],'y_range':[int(y.min()),int(y.max())],
                'polarities':np.unique(p).tolist(),'stats':m['stats'],'comparisons':{}}
        if aps.exists() and aps.stat().st_size == 2764800:
            frame = np.fromfile(aps,np.uint8).reshape(720,1280,3)
            ldr = ref.ldr_prepare(frame)
            ldr.tofile(dest/'ldr_uint8_hwc.bin')
        for filename,dt,shape,actual_name in [('voxel_q12_hwc.bin','<i4',(600,800,5),'voxel_q12_hwc.bin'),
                                             ('event_int8_hwc.bin','i1',(600,800,5),'event_int8_hwc.bin'),
                                             ('ldr_golden_0000.bin','u1',(600,800,3),'ldr_uint8_hwc.bin')]:
            if (src/filename).exists() and (dest/actual_name).exists():
                actual = np.fromfile(dest/actual_name,dtype=dt).reshape(shape)
                expected = np.fromfile(src/filename,dtype=dt).reshape(shape)
                item['comparisons'][filename] = compare(actual,expected)
        # Additional 720p APS samples share the crop-only path.
        for ap in sorted(src.glob('aps_frame_000[1-9].bin')):
            golden=src/ap.name.replace('aps_frame','ldr_golden')
            if golden.exists() and ap.stat().st_size==2764800:
                img=np.fromfile(ap,np.uint8).reshape(720,1280,3)
                a=ref.ldr_prepare(img); a.tofile(dest/(ap.stem+'_ldr.bin'))
                item['comparisons'][golden.name]=compare(a,np.fromfile(golden,np.uint8).reshape(600,800,3))
        expected_m = manifest.get('stats',{}).get('absmax')
        if expected_m is not None:
            item['comparisons']['manifest_absmax'] = compare(np.array(m['stats']['absmax']),np.array(expected_m))
        result['cases'].append(item)
        print(tag, 'accepted',item['accepted'],'M',m['stats']['absmax'],
              {k:v['result'] for k,v in item['comparisons'].items()},flush=True)
    # Audit every manifest entry against actual bytes and hashes, including missing APS.
    audit=[]
    for mp in (ORIG/'test_data').rglob('manifest.json'):
        m=json.loads(mp.read_text(encoding='utf-8')); entries=dict(m.get('files',{}))
        if 'events_file' in m:
            entries[m['events_file']['path']]=m['events_file']
        for nm,info in entries.items():
            pth=mp.parent/nm
            audit.append({'manifest':relative(mp),'file':nm,'exists':pth.exists(),
                          'claimed_bytes':info.get('bytes'),'actual_bytes':pth.stat().st_size if pth.exists() else None,
                          'bytes_match':pth.exists() and pth.stat().st_size==info.get('bytes'),
                          'sha_match':pth.exists() and sha(pth)==info.get('sha256')})
    result['manifest_audit']=audit
    # Transparent small hand calculation, including excluded upper window/ROI endpoints.
    records=eio.pack_records([240,240,240,1039,1040,240,240,239],
                             [60,60,60,659,60,60,59,60], [1,1,0,1,1,1,1,1],
                             [0,1250,1875,9999,5000,10000,5000,5000])
    eio.write_records(str(OUT/'hand_events.bin'),records)
    vox,sat=ref.events_to_voxel_q12(*eio.unpack_records(records),0,10000)
    v=ref.chw_to_hwc(vox); q,m=ref.quantize_int8(vox)
    result['hand']={'records':[{k:int(row[k]) for k in ['x','y','p','t']} for row in records],
                    'pixel_0_q12':v[0,0].tolist(),'pixel_last_q12':v[-1,-1].tolist(),
                    'pixel_0_int8':q[:,0,0].tolist(),'pixel_last_int8':q[:,-1,-1].tolist(),'absmax':m,'sat':sat}
    # Independent parsing via struct, independent voxel and quantizer on supplied 512-event stimulus.
    binary=(OUT/'evt_small_512.bin').read_bytes()
    decoded=list(struct.iter_unpack('<HHB3xQ',binary))
    rec=eio.read_records(str(OUT/'evt_small_512.bin'))
    vv,_=ref.events_to_voxel_q12(*eio.unpack_records(rec),0,10000)
    vh=ref.chw_to_hwc(vv); qq,_=ref.quantize_int8(vv)
    result['teaching']={'parse_matches':decoded==[tuple(map(int,[r['x'],r['y'],r['p'],r['t']])) for r in rec],
                        'voxel':compare(teaching_voxel(rec,0,10000),vh),
                        'quant':compare(teaching_quant(vh),ref.chw_to_hwc(qq)),
                        'hand':compare(teaching_voxel(records,0,10000),v)}
    # Exhaustive legal timestamp values against the literal RTL reciprocal expression.
    result['q12_rtl_expression']=[]
    for T,K in [(5000,879609302),(10000,439804651)]:
        dt=np.arange(T+1,dtype=np.int64)
        exact=ref.rint_div_half_even(dt*16384,T)
        approx=(dt*K+(1<<27))>>28
        result['q12_rtl_expression'].append({'T_us':T,'K':K,**compare(approx,exact)})
    # APS independent formula vs original function + expression range. No RTL simulation claim.
    sums=np.arange(2296,dtype=np.uint64)
    python_formula=np.clip(((sums+4)*1821)>>14,0,255)
    rtl_expression=(((sums+4)*1821)>>14)&255
    conventional=(sums+4)//9
    result['aps_formula']={'clip_vs_rtl_8bit':compare(python_formula,rtl_expression),
                           'fixed_vs_div9':compare(python_formula,conventional)}
    src=np.fromfile(ORIG/'test_data/gold_4k/aps_frame_0000.bin',np.uint8).reshape(2160,3840,3)
    independent=np.zeros((720,1280,3),np.uint32)
    for dy in range(3):
        for dx in range(3): independent += src[dy::3,dx::3,:]
    independent=np.clip(((independent+4)*1821)>>14,0,255).astype(np.uint8)
    result['teaching']['resize']=compare(independent,external.resize3x3_area(src))
    # Demonstrate the original final saturation vs sequential RTL saturation discrepancy.
    n=524289
    rr=eio.pack_records(np.full(n+1,240),np.full(n+1,60),np.r_[np.ones(n,np.uint8),0],np.zeros(n+1))
    ov,osat=ref.events_to_voxel_q12(*eio.unpack_records(rr),0,10000)
    sequential=(2**31-1)-4096
    result['overflow_counterexample']={'positive_events':n,'negative_events':1,'original_value':int(ov[0,0,0]),
                                       'original_sat':osat,'sequential_sat_value':sequential,
                                       'rtl_executed':False,'explanation':'RTL value derived from sat_add32, not simulation'}
    inventory=[]
    for pth in sorted((ORIG/'test_data').rglob('*')):
        if pth.is_file(): inventory.append({'path':relative(pth),'bytes':pth.stat().st_size,'sha256':sha(pth)})
    save(OUT/'data_inventory.json',inventory)
    result['seconds_total']=round(time.perf_counter()-begin,6)
    save(OUT/'results.json',result)
    print('Saved',relative(OUT/'results.json'),flush=True)


if __name__=='__main__':
    main()
