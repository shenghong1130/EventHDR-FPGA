import { createContext, useContext } from "react";
import type { ProjectData, GraphItem, GraphLink } from "./types";
export interface ExplorerContext extends ProjectData {
  selected: string | null;
  select: (id: string | null) => void;
  openSource: (path: string, line?: number) => void;
  theme: string;
  inspected: GraphItem | (GraphLink & { title: string }) | null;
  inspect: (object: GraphItem | (GraphLink & { title: string }) | null) => void;
  locked: boolean;
  toggleLock: () => void;
}
export const Context = createContext<ExplorerContext | null>(null);
export const useProject = () => {
  const value = useContext(Context);
  if (!value) throw new Error("工程数据尚未加载");
  return value;
};
export const fmt = (n: number) => n.toLocaleString("zh-CN");
export const mb = (n: number) =>
  `${(n / 1e6).toFixed(3)} MB / ${(n / 1048576).toFixed(3)} MiB`;
