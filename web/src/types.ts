export interface Evidence {
  path: string;
  line: number;
}
export interface Port {
  name: string;
  direction: string;
  width: string;
  type: string;
  line: number;
  group: string;
}
export interface Instance {
  module: string;
  name: string;
  line: number;
  parameters: string;
  connections: { port: string; signal: string }[];
  context: string;
  status: string;
  configurations: string[];
}
export interface RTLModule {
  id: string;
  name: string;
  sourcePath: string;
  line: number;
  endLine: number;
  parameters: { name: string; default: string; line: number }[];
  ports: Port[];
  states: string[];
  clockDomains: string[];
  instances: Instance[];
  parentInstances: {
    module: string;
    instance: string;
    path: string;
    line: number;
  }[];
  testbenches: string[];
  transitions: { to: string; line: number; context: string[] }[];
}
export interface SourceFile {
  path: string;
  name: string;
  size: number;
  extension: string;
  sha256: string;
  snapshot?: string;
  lines?: number;
}
export interface PythonFunction {
  id: string;
  name: string;
  path: string;
  line: number;
  endLine: number;
  signature: string;
  calls: string[];
  description: string;
}
export interface Register {
  name: string;
  offset: string;
  description: string;
  access: string;
  path: string;
  line: number;
  decodePath: string;
  decodeLine: number | null;
}
export interface Testbench {
  id: string;
  path: string;
  dut: string[];
  checks: { line: number; text: string }[];
  runners: string[];
  status: string;
  tool: string;
  header: string;
}
export interface Dataset {
  id: string;
  name: string;
  path: string;
  preview: string;
  files: { name: string; path: string; size: number }[];
}
export interface Project {
  name: string;
  generatedAt: string;
  fileCount: number;
  rtlCount: number;
  testbenchCount: number;
  functionsCount: number;
  issues: { title: string; detail: string }[];
}
export interface ProjectData {
  project: Project;
  modules: RTLModule[];
  sources: SourceFile[];
  functions: PythonFunction[];
  registers: Register[];
  testbenches: Testbench[];
  datasets: Dataset[];
  manifests: { path: string; data: Record<string, unknown> }[];
}
export interface ModuleInfo {
  title: string;
  category: string;
  description: string;
  io: string;
  memory: string;
  status: string;
  algorithms: string[];
  python: string[];
  docs: string[];
}
export interface GraphItem {
  /** Carry the active Scratch configuration into shared hover previews. */
  scratchNative?: boolean;
  id: string;
  title: string;
  subtitle?: string;
  tag?: string;
  kind?: string;
  module?: string;
  x: number;
  y: number;
  group?: boolean;
  width?: number;
  height?: number;
  description?: string;
  parentId?: string;
  visual?: string;
  math?: string;
  partitions?: string[];
  formula?: string;
  preview?: string;
  compact?: boolean;
  ports?: GraphPort[];
  evidence?: Evidence[];
  algorithm?: string;
}
export interface GraphPort {
  id: string;
  direction: "input" | "output";
  side: "left" | "right" | "top" | "bottom";
  /** Fraction of the node's side, shared by DOM Handles and routing. */
  offset?: number;
  label?: string;
  kind?: string;
}
export interface GraphLink {
  /** Canonical logical identities retained when L1 merges several L2 wires. */
  traceIds?: string[];
  source: string;
  target: string;
  label?: string;
  kind?: string;
  sourceHandle?: string;
  targetHandle?: string;
  description?: string;
  points?: { x: number; y: number }[];
  labelX?: number;
  labelY?: number;
  bidirectional?: boolean;
  logicalSource?: string;
  logicalTarget?: string;
  routePoints?: { x: number; y: number }[];
  labelText?: string;
  labelWidth?: number;
  labelHeight?: number;
  labelHidden?: boolean;
  routeState?: "precise" | "retained" | "temporary";
}
