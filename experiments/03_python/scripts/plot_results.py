"""Plots from actual original inputs and reproduced outputs; never edits web/originals."""
import json
from pathlib import Path
import sys
import numpy as np
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.patches import Rectangle

sys.dont_write_bytecode=True
ROOT=Path(__file__).resolve().parents[3]
BASE=ROOT/'experiments/03_python'
sys.path.insert(0,str(ROOT/'graduation_project/model'))
import event2d_io as eio
import gen_golden_from_events as gen
import preprocess_ref as ref

plt.rcParams.update({'font.size':10,'figure.dpi':110,'savefig.dpi':150})
descriptions=[]
def finish(fig,name,description):
    fig.tight_layout()
    fig.savefig(BASE/'images'/name,bbox_inches='tight')
    plt.close(fig)
    descriptions.append({'file':name,**description})

def main():
    rec=eio.read_records(str(ROOT/'graduation_project/test_data/out_golden/events_event2d.bin'))
    x,y,p,t=eio.unpack_records(rec)
    tm=(t>=0)&(t<10000); rm=eio.roi_mask(x,y); keep=tm&rm
    fig,ax=plt.subplots(2,3,figsize=(15,8))
    a=ax.ravel(); step=max(1,len(rec)//15000)
    a[0].scatter(x[::step],y[::step],s=1,c='#517b9c',alpha=.45)
    a[0].add_patch(Rectangle((240,60),800,600,fill=False,edgecolor='red',lw=2))
    a[0].set(title='Input spatial sample (red = ROI)',xlim=(0,1280),ylim=(720,0))
    for polarity,color in [(0,'#3169ae'),(1,'#c14242')]:
        ids=np.where(p==polarity)[0][::step]
        a[polarity+1].scatter(x[ids],y[ids],s=1,c=color,alpha=.4)
        a[polarity+1].set(title=f'Polarity p={polarity}: n={len(np.where(p==polarity)[0]):,}',xlim=(0,1280),ylim=(720,0))
    a[3].hist(t,bins=60,color='#4b7fa0'); a[3].set(title='Timestamp histogram',xlabel='t (us)',ylabel='events')
    a[4].bar(['Input','Time','Time + ROI'],[len(t),int(tm.sum()),int(keep.sum())],color=['#687d92','#328e9c','#c17c48'])
    a[4].set(title='Filtering counts',ylabel='events')
    ids=np.where(keep)[0][::step]
    a[5].scatter(x[ids].astype(int)-240,y[ids].astype(int)-60,s=1,c=p[ids],cmap='coolwarm',vmin=0,vmax=1)
    a[5].set(title='ROI local coordinates: blue=0 / red=1',xlim=(0,800),ylim=(600,0))
    finish(fig,'01_dvs_input.png',{'source':'graduation_project/test_data/out_golden/events_event2d.bin',
           'shape':[len(rec)],'dtype':str(eio.REC_DTYPE),'code':'event2d_io.read_records / roi_mask; preprocess_ref.events_to_voxel_q12',
           'display':'spatial sampling every 13 records; no numeric normalization; histograms use all records'})
    src=ROOT/'graduation_project/test_data/out_golden_real/frame_w1'
    rr=eio.read_records(str(src/'events_event2d.bin')); xx,yy,pp,tt=eio.unpack_records(rr)
    m=json.loads((src/'manifest.json').read_text(encoding='utf-8')); t0=m['window']['t0_us']; T=m['window']['T_us']
    mask=(tt>=t0)&(tt<t0+T)
    fig,ax=plt.subplots(1,2,figsize=(13,4))
    ax[0].hist(tt.astype(np.int64)-int(tt.min()),bins=100,color='#537e9f')
    ax[0].axvspan(t0-int(tt.min()),t0+T-int(tt.min()),alpha=.2,color='orange')
    ax[0].set(title=f'Full current file: {len(tt):,} events; orange = selected window',xlabel='t - file minimum (us)')
    ax[1].hist(tt[mask].astype(np.int64)-t0,bins=50,color='#ba7e43')
    ax[1].set(title=f'After half-open window: {int(mask.sum()):,} events',xlabel='t - t0 (us)')
    finish(fig,'02_window.png',{'source':str(src.relative_to(ROOT))+'/events_event2d.bin','shape':[len(rr)],'dtype':str(eio.REC_DTYPE),
           'code':'preprocess_ref.events_to_voxel_q12 keep mask','display':'all timestamps; histogram counts; no amplitude normalization'})
    v=np.fromfile(BASE/'outputs/from_existing_synth/voxel_q12_hwc.bin',dtype='<i4').reshape(600,800,5)
    q=np.fromfile(BASE/'outputs/from_existing_synth/event_int8_hwc.bin',dtype='i1').reshape(600,800,5)
    M=int(np.abs(v.astype(np.int64)).max())
    fig,ax=plt.subplots(2,6,figsize=(18,8),gridspec_kw={'width_ratios':[1,1,1,1,1,.05]})
    # A sparse 600x800 map becomes nearly white at notebook scale. Show the signed
    # absolute peak in each 8x8 block, using the same pixel for Q12 and INT8.
    # This is display sampling only; all comparisons retain full-resolution data.
    for c in range(5):
        vc=v[:,:,c].reshape(75,8,100,8).transpose(0,2,1,3).reshape(75,100,64)
        qc=q[:,:,c].reshape(75,8,100,8).transpose(0,2,1,3).reshape(75,100,64)
        ids=np.abs(vc.astype(np.int64)).argmax(axis=2)[...,None]
        vp=np.take_along_axis(vc,ids,axis=2)[...,0]
        qp=np.take_along_axis(qc,ids,axis=2)[...,0]
        imv=ax[0,c].imshow(vp,cmap='RdBu_r',vmin=-M,vmax=M,interpolation='nearest'); ax[0,c].set_title(f'Q12 bin {c} / M={M}')
        imq=ax[1,c].imshow(qp,cmap='RdBu_r',vmin=-127,vmax=127,interpolation='nearest'); ax[1,c].set_title(f'INT8 bin {c} / scale +/-127')
        for row in range(2): ax[row,c].set_axis_off()
    fig.suptitle('Display: signed absolute peak per 8x8 block (75x100); Q12/INT8 use the same source pixel',y=.99)
    fig.colorbar(imv,cax=ax[0,5],label='Q12 signed integer')
    fig.colorbar(imq,cax=ax[1,5],label='INT8 signed integer')
    finish(fig,'03_bins_q12_int8.png',{'source':'experiments/03_python/outputs/from_existing_synth/{voxel_q12_hwc,event_int8_hwc}.bin',
           'shape':[600,800,5],'dtype':'Q12 <i4; INT8 i1','code':'preprocess_ref.events_to_voxel_q12 / quantize_int8 / chw_to_hwc',
           'display':f'blue=negative, white=0, red=positive; common Q12 limits +/-{M}; INT8 +/-127; signed absolute peak per 8x8 block (75x100); same source pixel for both rows; color scaling only, no uint8 reinterpretation'})
    fig,ax=plt.subplots(1,2,figsize=(13,4))
    ax[0].hist(v.ravel(),bins=90,color='#377da1',log=True); ax[0].set(title='Q12 all 2,400,000 values',xlabel='integer Q12',ylabel='count (log)')
    ax[1].hist(q.ravel(),bins=np.arange(-128,129),color='#b46c40',log=True); ax[1].set(title='INT8 all 2,400,000 values',xlabel='signed INT8',ylabel='count (log)')
    finish(fig,'04_quant_hist.png',{'source':'same as 03_bins_q12_int8.png','shape':[600,800,5],'dtype':'int32 / int8',
           'code':'preprocess_ref.quantize_int8; numpy.histogram','display':'all elements including zeros; log count axis; no value normalization'})
    sums=np.arange(2296,dtype=np.uint64); fixed=((sums+4)*1821)>>14; plain=(sums+4)//9
    fig,ax=plt.subplots(figsize=(12,3)); ax.step(sums,fixed.astype(int)-plain.astype(int),where='mid',color='#ab6148')
    ax.set(title='Original fixed-point resize vs rounded division by 9',xlabel='sum of nine UINT8 pixels (0..2295)',ylabel='fixed - div9')
    finish(fig,'05_resize_rounding.png',{'source':'exhaustive mathematical sums 0..2295, not a camera frame','shape':[2296],'dtype':'uint64',
           'code':'gen_golden_from_events.resize3x3_area / ldr_path.sv rz_y0','display':'exact difference; no normalization; expression check only, not RTL simulation'})
    bgr=np.fromfile(ROOT/'graduation_project/test_data/gold_4k/aps_frame_0000.bin',np.uint8).reshape(2160,3840,3)
    small=gen.resize3x3_area(bgr); roi=small[60:660,240:1040,:]; ldr=ref.ldr_prepare(small)
    fig,ax=plt.subplots(2,3,figsize=(15,9))
    ax[0,0].imshow(bgr[:,:,::-1]); ax[0,0].set_title('4K BGR input, displayed as RGB')
    ax[0,1].imshow(small[:,:,::-1]); ax[0,1].add_patch(Rectangle((240,60),800,600,fill=False,edgecolor='#ffbe36',lw=2)); ax[0,1].set_title('720p resize + yellow ROI')
    ax[0,2].imshow(roi[:,:,::-1]); ax[0,2].set_title('BGR ROI, displayed with correct colors')
    ax[1,0].imshow(roi); ax[1,0].set_title('BGR bytes interpreted as RGB (teaching view)')
    ax[1,1].imshow(ldr); ax[1,1].set_title('Original BGR -> RGB, final LDR')
    ax[1,2].axis('off'); ax[1,2].text(0,.8,'Original pipeline\n4K (2160,3840,3) uint8\n-> 720p (720,1280,3) uint8\n-> ROI (600,800,3) uint8\n-> RGB output: 1,440,000 bytes\nNo gamma / no numeric normalization',va='top')
    for a in ax.ravel()[:5]: a.set_axis_off()
    finish(fig,'06_aps_pipeline.png',{'source':'graduation_project/test_data/gold_4k/aps_frame_0000.bin; outputs/gold_4k/ldr_uint8_hwc.bin',
           'shape':'2160x3840x3 -> 720x1280x3 -> 600x800x3','dtype':'uint8',
           'code':'gen_golden_from_events.resize3x3_area; preprocess_ref.ldr_prepare',
           'display':'uint8 RGB display 0..255; BGR reversed for display except labeled incorrect-color teaching panel; no numeric normalization; downsampled by renderer only'})
    (BASE/'outputs/figure_metadata.json').write_text(json.dumps(descriptions,ensure_ascii=False,indent=2),encoding='utf-8')
    print('Saved',len(descriptions),'figures')

if __name__=='__main__': main()
