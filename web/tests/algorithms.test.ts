import { describe, it, expect } from "vitest";
import {
  dataVolumes,
  decodeEvent,
  encodeEvent,
  offset,
  q12,
  quantize,
  resize3x3,
  roi,
  roundEvenDiv,
  sat32,
  splitBurst,
  transactionSchedule,
} from "../src/utils/algorithms";
import reference from "./reference-vectors.json";

describe("原始 Python 参考交叉验证", () => {
  for (const vector of reference.weights)
    it(`穷举 T=${vector.T} 的全部合法 dt（含数学端点）`, () => {
      for (let dt = 0; dt <= vector.T; dt++) {
        const r = q12(dt, vector.T);
        expect(r.exact, `dt=${dt}`).toBe(vector.expected[dt]);
        expect(r.rtl, `RTL dt=${dt}`).toBe(vector.expected[dt]);
        expect(r.wl + r.wr).toBe(4096);
      }
    });
  for (const [i, vector] of reference.quantization.entries())
    it(`量化矩阵 ${i} ${vector.mode} M=${vector.m}`, () => {
      const actual = quantize(vector.values, vector.mode);
      expect(actual.m).toBe(vector.m);
      expect(actual.q).toEqual(vector.expected);
    });
});
describe("记录、边界和内存布局", () => {
  it("Event2D 小端解码保留 uint64 最大值与 padding", () => {
    const decoded = decodeEvent(
      "34 12 78 56 01 aa bb cc ff ff ff ff ff ff ff ff",
    );
    expect(decoded).toMatchObject({
      x: 0x1234,
      y: 0x5678,
      p: 1,
      pad: [170, 187, 204],
      t: "18446744073709551615",
    });
    expect(decodeEvent(encodeEvent(1040, 660, 0, 9007199254740993n)).t).toBe(
      "9007199254740993",
    );
  });
  it("无效记录不猜测", () => {
    expect(() => decodeEvent("00 ff")).toThrow();
    expect(() => decodeEvent("zz".repeat(16))).toThrow();
  });
  it("ROI 包含左上，排除右下边界", () => {
    expect(roi(240, 60)).toEqual({ keep: true, x: 0, y: 0 });
    expect(roi(1039, 659).keep).toBe(true);
    expect(roi(1040, 659).keep).toBe(false);
    expect(roi(1039, 660).keep).toBe(false);
    expect(roi(239, 60).keep).toBe(false);
  });
  it("Q12 教学例 3125/10000 及整数节点", () => {
    expect(q12(3125, 10000)).toMatchObject({
      exact: 5120,
      left: 1,
      right: 2,
      wl: 3072,
      wr: 1024,
    });
    expect(q12(5000, 10000)).toMatchObject({ left: 2, wl: 4096, wr: 0 });
    expect(() => q12(1, 9999)).toThrow();
  });
  it("正负 tie-even 舍入与 legacy 不对称", () => {
    expect([-5, -3, -1, 1, 3, 5].map((n) => roundEvenDiv(n, 2))).toEqual([
      -2, -2, 0, 0, 2, 2,
    ]);
    expect(quantize([-2, -1, 0, 1, 2], "tie_even").q).toEqual([
      -127, -64, 0, 64, 127,
    ]);
    expect(quantize([-2, -1, 0, 1, 2], "legacy").q).toEqual([
      -126, -63, 0, 64, 127,
    ]);
  });
  it("全零量化及 INT32 负最小值 absmax", () => {
    expect(quantize([0, 0])).toEqual({ m: 0, q: [0, 0] });
    expect(quantize([-2147483648, 2147483647]).m).toBe(2147483648);
  });
  it("逐次饱和后逆向贡献，不声称和最终 clip 等价", () => {
    expect(sat32(2147483647 + 4096)).toEqual({
      value: 2147483647,
      saturated: true,
    });
    expect(sat32(-2147483648 - 1)).toEqual({
      value: -2147483648,
      saturated: true,
    });
    expect(sat32(sat32(2147483647 + 4096).value - 4096).value).toBe(2147479551);
  });
  it("HWC 最后一个元素与 CHW 转换", () => {
    expect(offset(799, 599, 4).hwc).toBe(9599996);
    expect(offset(799, 599, 4, 800, 600, 1).hwc).toBe(2399999);
    expect(offset(2, 3, 1)).toEqual({ hwc: 48044, chw: 1929608 });
  });
  it("3×3 整数平均规则在完整求和域与四舍五入除9一致", () => {
    for (let sum = 0; sum <= 2295; sum++)
      expect(Math.floor(((sum + 4) * 1821) / 16384)).toBe(
        Math.floor((sum + 4) / 9),
      );
    const pixels = Array.from({ length: 9 }, () => [10, 20, 30]).flat();
    expect(resize3x3(pixels)).toEqual({ bgr: [10, 20, 30], rgb: [30, 20, 10] });
  });
  it("数据体积与流量口径", () => {
    expect(dataVolumes(97000, 15)).toMatchObject({
      input: 1552000,
      aps: 24883200,
      scratch: 9600000,
      event: 2400000,
      ldr: 1440000,
      scanTraffic: 19200000,
      ioBytesPerSec: 454128000,
    });
  });
});
describe("AXI 教学模型约束", () => {
  it("在 4KB 边界拆分 INCR burst", () => {
    const parts = splitBurst(0x1fc0, 12, 32);
    expect(parts).toEqual([
      { address: 0x1fc0, beats: 2, bytes: 64 },
      { address: 0x2000, beats: 10, bytes: 320 },
    ]);
    for (const p of parts)
      expect(Math.floor(p.address / 4096)).toBe(
        Math.floor((p.address + p.bytes - 1) / 4096),
      );
    expect(() => splitBurst(3, 10, 32)).toThrow();
  });
  it("遵守 burst 最大长度且不丢 beat", () => {
    const parts = splitBurst(0, 400, 32, 64);
    expect(parts.reduce((n, p) => n + p.beats, 0)).toBe(400);
    expect(parts.every((p) => p.beats <= 64)).toBe(true);
  });
  it("请求发射与完成队列不超深度", () => {
    const s = transactionSchedule(12, 12, 4);
    expect(s.cycles).toBe(39);
    expect(transactionSchedule(12, 12, 1).cycles).toBe(144);
    for (let t = 0; t <= s.cycles; t++)
      expect(
        s.issue.filter((v, i) => v <= t && s.completion[i] > t).length,
      ).toBeLessThanOrEqual(4);
  });
});
