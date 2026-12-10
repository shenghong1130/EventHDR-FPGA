"""Build independent numeric fixtures from the unchanged original Python model.

Run with python -B; sys.dont_write_bytecode also protects model/ from __pycache__.
"""
import sys,json
from pathlib import Path
sys.dont_write_bytecode=True
WEB=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(WEB.parent/'graduation_project/model'))
import numpy as np
import preprocess_ref as ref

def main():
    weights=[]
    for T in [5000,10000]:
        dt=np.arange(T+1,dtype=np.int64)
        weights.append({'T':T,'expected':ref.rint_div_half_even(dt*16384,T).tolist()})
    cases=[];rng=np.random.default_rng(45)
    for m in [0,1,2,3,127,128,4096,45175851,2147483647,2147483648]:
        vals=np.array([-m,m,0,-1,1,-m//2,m//2]+rng.integers(-m,m+1,40).tolist(),dtype=np.int64) if m else np.zeros(10,dtype=np.int64)
        vals=np.clip(vals,-2147483648,2147483647).astype(np.int32)
        for mode in ['tie_even','legacy']:
            q,M=ref.quantize_int8(vals,mode)
            cases.append({'values':vals.tolist(),'mode':mode,'m':M,'expected':q.tolist()})
    (WEB/'tests/reference-vectors.json').write_text(json.dumps({'provenance':'model/preprocess_ref.py unchanged; NumPy '+np.__version__,'weights':weights,'quantization':cases},ensure_ascii=False),encoding='utf-8')
    print('Reference vectors: 15002 Q12 timestamps and 20 quantization matrices from original Python functions.')
if __name__=='__main__':main()
