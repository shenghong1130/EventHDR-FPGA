"""Additional source-based diagnostics, original arithmetic checker, legacy teaching comparison."""
from pathlib import Path
import json
import sys
import numpy as np
from reproduce import ROOT, BASE, OUT, ORIG, run, compare, save, eio, ref, external
import legacy_teaching as old

def main():
    result={}
    result['original_quant_checker']=run('original_quant_checker',[
        'graduation_project/tools/check_kq_equiv.py','--data',
        'experiments/03_python/outputs/gold_4k/voxel_q12_hwc.bin',
        'experiments/03_python/outputs/gold_4k/event_int8_hwc.bin'])
    rec=eio.read_records(str(OUT/'evt_small_512.bin'))
    v,sat=ref.events_to_voxel_q12(*eio.unpack_records(rec),0,10000)
    q,m=ref.quantize_int8(v)
    lv,selected,used=old.demo_voxel(rec,t_end=10000,duration=10000)
    lq,lm=old.demo_quantize(lv)
    image=np.fromfile(ORIG/'test_data/gold_4k/aps_frame_0000.bin',np.uint8).reshape(2160,3840,3)
    result['preserved_teaching']={'read':compare(old.demo_read_event2d(OUT/'evt_small_512.bin')['t'],rec['t']),
                                 'voxel':compare(lv,ref.chw_to_hwc(v)), 'quant':compare(lq,ref.chw_to_hwc(q)),
                                 'ldr':compare(old.demo_ldr(image),ref.ldr_prepare(external.resize3x3_area(image))),
                                 'selected':selected,'accepted':used,'absmax':lm}
    # Manifest describes a window slice, but supplied file contains the full stream.
    # Probe the historical n-record prefix to identify the stale frame_w1 tensors.
    src=ORIG/'test_data/out_golden_real/frame_w1'
    manifest=json.loads((src/'manifest.json').read_text(encoding='utf-8'))
    rec=eio.read_records(str(src/'events_event2d.bin'))[:manifest['window']['events_in_file']]
    v,_=ref.events_to_voxel_q12(*eio.unpack_records(rec),manifest['window']['t0_us'],10000)
    q,m=ref.quantize_int8(v)
    result['frame_w1_prefix_probe']={'records':len(rec),'accepted':int(external.kept_count(*eio.unpack_records(rec)[:2],eio.unpack_records(rec)[3],manifest['window']['t0_us'],10000)),
       'absmax':m,'voxel':compare(ref.chw_to_hwc(v),np.fromfile(src/'voxel_q12_hwc.bin','<i4').reshape(600,800,5)),
       'int8':compare(ref.chw_to_hwc(q),np.fromfile(src/'event_int8_hwc.bin','i1').reshape(600,800,5))}
    eio.write_records(str(OUT/'case2_first97532.bin'),rec)
    result['case2_configured_command']=run('case2_configured',[
        'graduation_project/model/gen_golden_from_events.py','--events','experiments/03_python/outputs/case2_first97532.bin',
        '--out','experiments/03_python/outputs/case2_configured','--t0','2796335','--T-us','10000',
        '--aps-bgr','graduation_project/test_data/gold_4k/aps_frame_0000.bin','--resize3x3'])
    # Documented delivery case_3 uses a centered window and one local-coordinate hot pixel.
    # This adapter supplies configuration the original model does not implement itself.
    src3=ORIG/'test_data/gold_4k_c3'
    rec=eio.read_records(str(src3/'events_event2d.bin'))
    not_hot=~((rec['x']==240+65)&(rec['y']==60+95))
    filtered=rec[not_hot]
    eio.write_records(str(OUT/'case3_hot_filtered.bin'),filtered)
    center=2853339-33931//2
    t0=center-10000//2
    result['case3_configured_command']=run('case3_configured',[
        'graduation_project/model/gen_golden_from_events.py','--events','experiments/03_python/outputs/case3_hot_filtered.bin',
        '--out','experiments/03_python/outputs/case3_configured','--t0',str(t0),'--T-us','10000',
        '--aps-bgr','graduation_project/test_data/gold_4k_c3/aps_frame_0000.bin','--resize3x3'])
    result['case3_configured']={'center':center,'t0':t0,'T_us':10000,'input_records':len(rec),
        'filtered_records':len(filtered),'hot_local':[65,95],'hot_sensor':[305,155],
        'configuration_source':'graduation_project/docs/测试流程_软件侧_20261028.md section 6',
        'manifest':json.loads((OUT/'case3_configured/manifest.json').read_text(encoding='utf-8'))['stats'],
        'comparisons':{}}
    for nm,dt,shape,onm in [('voxel_q12_hwc.bin','<i4',(600,800,5),'voxel_q12_hwc.bin'),
                            ('event_int8_hwc.bin','i1',(600,800,5),'event_int8_hwc.bin'),
                            ('ldr_golden_0000.bin','u1',(600,800,3),'ldr_uint8_hwc.bin')]:
        result['case3_configured']['comparisons'][nm]=compare(
            np.fromfile(OUT/'case3_configured'/onm,dt).reshape(shape),np.fromfile(src3/nm,dt).reshape(shape))
    # Retain the failure caused by the prose formula's floor instead of the RTL ceil.
    result['case3_document_formula_probe']=result.pop('case3_configured')
    result['case3_document_formula_command']=result.pop('case3_configured_command')
    (BASE/'logs/case3_document_formula.log').write_bytes((BASE/'logs/case3_configured.log').read_bytes())
    result['case3_document_formula_command']['log']='experiments/03_python/logs/case3_document_formula.log'
    center=2853339-((33931+1)>>1)
    t0=center-5000
    result['case3_configured_command']=run('case3_configured',[
        'graduation_project/model/gen_golden_from_events.py','--events','experiments/03_python/outputs/case3_hot_filtered.bin',
        '--out','experiments/03_python/outputs/case3_configured','--t0',str(t0),'--T-us','10000',
        '--aps-bgr','graduation_project/test_data/gold_4k_c3/aps_frame_0000.bin','--resize3x3'])
    result['case3_configured']={'center':center,'t0':t0,'T_us':10000,'input_records':len(rec),
        'filtered_records':len(filtered),'hot_local':[65,95],'hot_sensor':[305,155],
        'configuration_source':'efhi_preprocess_top.sv:592-594; 测试流程_软件侧_20261028.md section 6 numeric example',
        'manifest':json.loads((OUT/'case3_configured/manifest.json').read_text(encoding='utf-8'))['stats'],
        'comparisons':{}}
    for nm,dt,shape,onm in [('voxel_q12_hwc.bin','<i4',(600,800,5),'voxel_q12_hwc.bin'),
                            ('event_int8_hwc.bin','i1',(600,800,5),'event_int8_hwc.bin'),
                            ('ldr_golden_0000.bin','u1',(600,800,3),'ldr_uint8_hwc.bin')]:
        result['case3_configured']['comparisons'][nm]=compare(
            np.fromfile(OUT/'case3_configured'/onm,dt).reshape(shape),np.fromfile(src3/nm,dt).reshape(shape))
    result['external_assets']={p:Path(p).exists() for p in [
        'D:/1.Project/3DGS/DVS_camera/data/frame/format_info.txt',
        'D:/1.Project/3DGS/DVS_camera/data/frame/dvs_events.bin',
        'D:/1.Project/3DGS/DVS_camera/data/frame/aps_frame.raw',
        'D:/1.Project/3DGS/DVS_camera/data/frame1/aps_frame.raw',
        'd:/1.Project/3DGS/DVS_camera/rehdr06_cpu_run/golden_demo',
    ]}
    save(OUT/'additional_results.json',result)
    print(json.dumps(result,ensure_ascii=False,indent=2))

if __name__=='__main__': main()
