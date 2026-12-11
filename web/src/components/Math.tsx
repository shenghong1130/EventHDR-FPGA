import { useMemo } from "react";
import katex from "katex";
import "katex/dist/katex.min.css";

export function MathText({
  tex,
  block = false,
}: {
  tex: string;
  block?: boolean;
}) {
  const html = useMemo(
    () =>
      katex.renderToString(tex, {
        displayMode: block,
        throwOnError: false,
        strict: "ignore",
        output: "htmlAndMathml",
      }),
    [tex, block],
  );
  return (
    <span
      className={block ? "math-block" : "math-inline"}
      dangerouslySetInnerHTML={{ __html: html }}
    />
  );
}
export const InlineMath = ({ tex }: { tex: string }) => <MathText tex={tex} />;
export const BlockMath = ({ tex }: { tex: string }) => (
  <MathText tex={tex} block />
);
export function TensorShape({
  dimensions,
}: {
  dimensions: (number | string)[];
}) {
  return <InlineMath tex={dimensions.join(" \\times ")} />;
}
export function EngineeringUnit({
  value,
  unit,
}: {
  value: number | string;
  unit: string;
}) {
  return (
    <InlineMath
      tex={`${value}\\,\\mathrm{${unit.replace(/[^A-Za-z0-9/]/g, "")}}`}
    />
  );
}
export const algorithmMath: Record<string, string> = {
  event2d: String.raw`\underbrace{x_{16},y_{16},p_8,\mathrm{pad}_{24},t_{64}}_{128\;\mathrm{bits}\;=\;16\;\mathrm B}`,
  window: String.raw`t_0=t_{\mathrm{end}}-T,\qquad t\in[t_0,t_{\mathrm{end}})`,
  roi: String.raw`240\le x<1040,\quad60\le y<660,\quad(x',y')=(x-240,y-60)`,
  q12: String.raw`u_{\mathrm{Q12}}=\operatorname{round}_{\mathrm{even}}\!\left(\frac{16384\,\Delta t}{T}\right),\quad b_L=u_{\mathrm{Q12}}\!\gg12,\quad w_R=u_{\mathrm{Q12}}\bmod4096,\quad w_L=4096-w_R`,
  voxel: String.raw`V[y,x,c]\gets\operatorname{sat}_{32}\!\left(V[y,x,c]+p\,w\right)`,
  rmw: String.raw`\mathrm{Offset}=((y\cdot800+x)\cdot5+c)\cdot4\;\mathrm B`,
  absmax: String.raw`M=\max_i|V_i|`,
  quant: String.raw`q_i=\operatorname{clip}_{[-128,127]}\!\left(\operatorname{round}_{\mathrm{even}}\!\left(\frac{127V_i}{M}\right)\right),\quad M=0\Rightarrow q_i=0`,
  resize: String.raw`\bar p=\left\lfloor\frac{(\sum_{j=0}^{8}p_j+4)\cdot1821}{2^{14}}\right\rfloor,\qquad\mathrm{RGB}=\operatorname{reverse}(\mathrm{BGR})`,
  layout: String.raw`\mathrm{HWC}=(yW+x)C+c,\qquad\mathrm{CHW}=(cH+y)W+x`,
};
