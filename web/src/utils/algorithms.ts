export function roundEvenDiv(num: number, den: number): number {
  if (!Number.isSafeInteger(num) || !Number.isSafeInteger(den) || den <= 0)
    throw new Error("需要安全整数且分母大于 0");
  const sign = num < 0 ? -1 : 1,
    a = Math.abs(num),
    q = Math.floor(a / den),
    r = a % den;
  const result =
    sign * (q + (2 * r > den || (2 * r === den && q % 2 === 1) ? 1 : 0));
  return result === 0 ? 0 : result;
}
export function q12(dt: number, T: number) {
  if (![5000, 10000].includes(T) || !Number.isInteger(dt) || dt < 0 || dt > T)
    throw new Error("dt 必须在 [0,T]，T 为 5000 或 10000");
  const exact = roundEvenDiv(dt * 16384, T),
    k = T === 5000 ? 879609302 : 439804651;
  const rtl = Math.min(16384, Math.floor((dt * k + 134217728) / 2 ** 28));
  return {
    u: (4 * dt) / T,
    exact,
    rtl,
    k,
    left: Math.floor(rtl / 4096),
    right: Math.floor(rtl / 4096) + 1,
    wl: 4096 - (rtl % 4096),
    wr: rtl % 4096,
  };
}
export function quantize(values: number[], mode = "tie_even") {
  const m = values.reduce((a, v) => Math.max(a, Math.abs(v)), 0);
  return {
    m,
    q: values.map((v) => {
      const result = !m
        ? 0
        : Math.max(
            -128,
            Math.min(
              127,
              mode === "legacy"
                ? Math.trunc((2 * 127 * v + m) / (2 * m))
                : roundEvenDiv(127 * v, m),
            ),
          );
      return result === 0 ? 0 : result;
    }),
  };
}
export function sat32(value: number) {
  return {
    value: Math.max(-2147483648, Math.min(2147483647, value)),
    saturated: value > 2147483647 || value < -2147483648,
  };
}
export function roi(x: number, y: number) {
  return {
    keep: x >= 240 && x < 1040 && y >= 60 && y < 660,
    x: x - 240,
    y: y - 60,
  };
}
export function offset(
  x: number,
  y: number,
  c: number,
  w = 800,
  h = 600,
  b = 4,
) {
  return { hwc: ((y * w + x) * 5 + c) * b, chw: ((c * h + y) * w + x) * b };
}
export function decodeEvent(hex: string) {
  const chars = hex.replace(/\s/g, "");
  if (!/^[\da-f]{32}$/i.test(chars))
    throw new Error("请输入恰好 16 字节（32 个十六进制字符）");
  const bytes = Uint8Array.from(chars.match(/../g)!, (v) => parseInt(v, 16));
  const view = new DataView(bytes.buffer);
  return {
    x: view.getUint16(0, true),
    y: view.getUint16(2, true),
    p: view.getUint8(4),
    pad: [...bytes.slice(5, 8)],
    t: view.getBigUint64(8, true).toString(),
    bytes: [...bytes],
  };
}
export function encodeEvent(x: number, y: number, p: number, t: bigint) {
  const a = new Uint8Array(16),
    v = new DataView(a.buffer);
  v.setUint16(0, x, true);
  v.setUint16(2, y, true);
  v.setUint8(4, p);
  v.setBigUint64(8, t, true);
  return [...a].map((b) => b.toString(16).padStart(2, "0")).join(" ");
}
export function resize3x3(values: number[]) {
  if (
    values.length !== 27 ||
    values.some((v) => !Number.isInteger(v) || v < 0 || v > 255)
  )
    throw new Error("需要 9 个 BGR 像素（27 个 0..255 整数）");
  const bgr = [0, 1, 2].map((c) =>
    Math.floor(
      ((values.filter((_, i) => i % 3 === c).reduce((a, b) => a + b, 0) + 4) *
        1821) /
        16384,
    ),
  );
  return { bgr, rgb: [...bgr].reverse() };
}
export function dataVolumes(n: number, fps: number, w = 800, h = 600) {
  const scratch = w * h * 5 * 4,
    event = w * h * 5,
    ldr = w * h * 3,
    input = n * 16,
    aps = 24883200;
  return {
    scratch,
    event,
    ldr,
    input,
    aps,
    uniqueBytes: input + aps + scratch + event + ldr,
    ioBytesPerSec: (input + aps + event + ldr) * fps,
    scanTraffic: scratch * 2,
  };
}
export function splitBurst(
  address: number,
  beats: number,
  beatBytes: number,
  maxBeats = 256,
) {
  if (
    beats < 1 ||
    !Number.isInteger(beats) ||
    !Number.isInteger(beatBytes) ||
    beatBytes < 1 ||
    4096 % beatBytes ||
    address % beatBytes
  )
    throw new Error("地址应按 beat 对齐，beatBytes 应整除 4096");
  const parts = [];
  while (beats > 0) {
    const count = Math.min(
      beats,
      maxBeats,
      Math.floor((4096 - (address % 4096)) / beatBytes),
    );
    parts.push({ address, beats: count, bytes: count * beatBytes });
    address += count * beatBytes;
    beats -= count;
  }
  return parts;
}
export function transactionSchedule(
  count: number,
  latency: number,
  depth: number,
) {
  const completion: number[] = [],
    issue: number[] = [];
  for (let i = 0; i < count; i++) {
    const start = i < depth ? i : Math.max(i, completion[i - depth]);
    issue.push(start);
    completion.push(start + latency);
  }
  return { issue, completion, cycles: completion.at(-1) ?? 0 };
}
