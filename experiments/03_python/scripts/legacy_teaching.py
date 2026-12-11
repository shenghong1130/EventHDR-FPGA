# Archived teaching implementation from previous 03; auxiliary only.
from pathlib import Path
import numpy as np

EVENT_DTYPE = np.dtype([
    ('x', '<u2'), ('y', '<u2'), ('p', 'u1'),
    ('pad', 'V3'), ('t', '<u8'),
])
Q = 4096
BINS = 5
ROI = (240, 60, 800, 600)  # x0, y0, width, height
T_END, T = 100000, 10000


def demo_read_event2d(path):
    path = Path(path)
    if path.stat().st_size % EVENT_DTYPE.itemsize:
        raise ValueError('Event2D file length is not a multiple of 16')
    events = np.fromfile(path, dtype=EVENT_DTYPE)
    if np.any(events['t'][1:] < events['t'][:-1]):
        raise ValueError('Timestamps must be nondecreasing')
    return events


def round_even_ratio(n, d):
    """Exact integer round-to-nearest, ties-to-even; d > 0."""
    n, d = int(n), int(d)
    if d <= 0:
        raise ValueError('Denominator must be positive')
    q, r = divmod(abs(n), d)
    q += int(2*r > d or (2*r == d and q % 2 == 1))
    return -q if n < 0 else q


def demo_window(events, t_end, duration):
    if duration not in (5000, 10000) or not duration <= t_end <= 2**64-1:
        raise ValueError('Invalid default-mode time window')
    t0 = t_end - duration
    ts = events['t']
    if np.any(ts[1:] < ts[:-1]):
        raise ValueError('Timestamps must be nondecreasing')
    lo = int(np.searchsorted(ts, np.uint64(t0), side='left'))
    hi = int(np.searchsorted(ts, np.uint64(t_end), side='left'))
    return events[lo:hi], t0


def demo_weights(dt, duration):
    if not 0 <= dt < duration:
        raise ValueError('Event outside time window')
    u_q = round_even_ratio(dt * (BINS-1) * Q, duration)
    left, wr = u_q >> 12, u_q & (Q-1)
    return ((left, Q-wr), (left+1, wr))


def demo_voxel(events, t_end=T_END, duration=T, roi=ROI):
    x0, y0, width, height = roi
    if not (0 <= x0 < x0+width <= 1280 and
            0 <= y0 < y0+height <= 720):
        raise ValueError('ROI outside sensor')
    selected, t0 = demo_window(events, t_end, duration)
    v = np.zeros((height, width, BINS), dtype=np.int32)
    used = 0
    limits = np.iinfo(np.int32)
    for e in selected:
        x, y = int(e['x'])-x0, int(e['y'])-y0
        if not (0 <= x < width and 0 <= y < height):
            continue
        p = 1 if int(e['p']) & 1 else -1
        dt = int(e['t'])-t0
        used += 1
        for c, w in demo_weights(dt, duration):
            if not (0 <= c < BINS) or w == 0:
                continue
            new = int(v[y, x, c]) + p*w
            if not limits.min <= new <= limits.max:
                raise OverflowError('Teaching model: int32 overflow')
            v[y, x, c] = new
    return v, len(selected), used


def demo_quantize(v):
    a = v.astype(np.int64)  # safe for abs(INT32_MIN) and *127
    m = int(np.max(np.abs(a))) if a.size else 0
    if m == 0:
        return np.zeros(v.shape, dtype=np.int8), m
    n = np.abs(a) * 127
    q, r = np.divmod(n, m)
    q += ((2*r > m) | ((2*r == m) & (q % 2 == 1)))
    q = np.where(a < 0, -q, q)
    return np.clip(q, -128, 127).astype(np.int8), m


def demo_resize3(image):
    if image.ndim != 3 or image.shape[2] != 3 or image.dtype != np.uint8:
        raise ValueError('Expected HWC uint8 image')
    h, w, c = image.shape
    if h % 3 or w % 3:
        raise ValueError('Image dimensions must be divisible by 3')
    sums = image.reshape(h//3, 3, w//3, 3, c).sum(
        axis=(1, 3), dtype=np.uint32)
    return ((sums + 4)//9).astype(np.uint8)


def demo_ldr(aps_4k, roi=ROI):
    if aps_4k.shape != (2160, 3840, 3):
        raise ValueError('Expected 4K BGR888 input')
    x0, y0, w, h = roi
    if not (0 <= x0 < x0+w <= 1280 and 0 <= y0 < y0+h <= 720):
        raise ValueError('ROI outside resized image')
    small = demo_resize3(aps_4k)
    return np.ascontiguousarray(small[y0:y0+h, x0:x0+w, ::-1])


def make_events(rows):
    events = np.zeros(len(rows), dtype=EVENT_DTYPE)
    for i, (x, y, p, t) in enumerate(rows):
        events[i]['x'] = x
        events[i]['y'] = y
        events[i]['p'] = p
        events[i]['t'] = t
    return events


def main():
    out = Path(__file__).resolve().parent / 'outputs'
    out.mkdir(exist_ok=True)
    assert EVENT_DTYPE.itemsize == 16
    assert [EVENT_DTYPE.fields[k][1] for k in ('x','y','p','pad','t')] == [0,2,4,5,8]
    for n, d, expect in [(5,2,2), (7,2,4), (-5,2,-2), (-7,2,-4)]:
        assert round_even_ratio(n,d) == expect

    events = make_events([
        (240,60,1,89999), (241,60,1,90000),
        (240,60,1,93125), (240,60,0,95000),
        (240,60,1,100000),
    ])
    events.tofile(out/'demo_events.bin')
    assert events[2].tobytes().hex(' ') == 'f0 00 3c 00 01 00 00 00 c5 6b 01 00 00 00 00 00'
    events = demo_read_event2d(out/'demo_events.bin')
    v, selected, used = demo_voxel(events)
    q, m = demo_quantize(v)
    assert (selected, used, m) == (3,3,4096)
    assert v[0,0].tolist() == [0,3072,-3072,0,0]
    assert v[0,1].tolist() == [4096,0,0,0,0]
    assert q[0,0].tolist() == [0,95,-95,0,0]
    assert q[0,1].tolist() == [127,0,0,0,0]
    assert np.count_nonzero(v) == 3 and int(v.sum(dtype=np.int64)) == 4096

    # ROI edges and repeated timestamp: 2 inside, 2 outside.
    edges = make_events([(239,60,1,90000), (240,60,1,90000),
                         (1039,659,1,90000), (1040,659,1,90000)])
    ev, n, valid = demo_voxel(edges)
    assert (n,valid) == (4,2) and ev[0,0,0] == ev[599,799,0] == 4096
    # Same address, opposite polarities cancel exactly.
    cancel = make_events([(240,60,1,93125), (240,60,0,93125)])
    cv, _, _ = demo_voxel(cancel)
    cq, cm = demo_quantize(cv)
    assert cm == 0 and not np.any(cq)
    empty, _, _ = demo_voxel(make_events([]))
    assert not np.any(empty)
    assert demo_weights(3125,10000) == ((1,3072),(2,1024))
    for duration in (5000,10000):
        assert demo_weights(0,duration) == ((0,4096),(1,0))
        for dt in (0,1,duration-1):
            weights = demo_weights(dt,duration)
            assert sum(w for _,w in weights) == Q
            assert all(0 <= c < BINS or w == 0 for c,w in weights)
    half, hm = demo_quantize(np.array([-8192,-4096,0,4096,8192],dtype=np.int32))
    assert hm == 8192 and half.tolist() == [-127,-64,0,64,127]
    extreme, em = demo_quantize(np.array([-2**31,2**31-1],dtype=np.int32))
    assert em == 2**31 and extreme.tolist() == [-127,127]

    # 3x3 local average and a noninteger nearest-rounding case.
    block = np.repeat(np.arange(10,100,10,dtype=np.uint8).reshape(3,3,1),3,axis=2)
    assert demo_resize3(block)[0,0].tolist() == [50,50,50]
    block2 = np.zeros((3,3,3),dtype=np.uint8)
    block2[0,0] = [5,4,255]
    assert demo_resize3(block2)[0,0].tolist() == [1,0,28]

    # Synthetic full-size APS, not a real camera frame.
    aps = np.empty((2160,3840,3), dtype=np.uint8)
    aps[:] = [10,20,30]  # BGR
    aps[180:183,720:723] = [40,50,60]  # first ROI pixel
    ldr = demo_ldr(aps)
    assert ldr.shape == (600,800,3) and ldr.dtype == np.uint8
    assert ldr[0,0].tolist() == [60,50,40]
    assert ldr[0,1].tolist() == [30,20,10]

    assert np.array_equal(v, v.transpose(2,0,1).transpose(1,2,0))
    assert (v.shape, v.dtype) == ((600,800,5), np.dtype('int32'))
    assert q.shape == (600,800,5) and q.dtype == np.int8
    aps.tofile(out/'demo_aps_bgr.bin')
    for name, a, dtype, size in [
        ('demo_q12_hwc',v,'<i4',9600000),
        ('demo_event_int8_hwc',q,'i1',2400000),
        ('demo_ldr_uint8_hwc',ldr,'u1',1440000),
    ]:
        a = np.ascontiguousarray(a,dtype=dtype)
        np.save(out/(name+'.npy'),a)
        path = out/(name+'.bin')
        a.tofile(path)
        assert path.stat().st_size == size
        assert np.array_equal(np.fromfile(path,dtype=dtype).reshape(a.shape),a)
        print(name, a.shape, a.dtype, size, 'bytes')
    assert (out/'demo_events.bin').stat().st_size == 80
    assert (out/'demo_aps_bgr.bin').stat().st_size == 24883200
    print(f'events={len(events)}, window={selected}, roi={used}, M={m}')
    print('DEMO PASS')


if __name__ == '__main__':
    main()
