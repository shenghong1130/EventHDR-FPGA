import type { GraphItem, GraphLink } from "../types";
import { systemGraph } from "./engineeringGraphs";
import { moduleSchematic } from "./moduleSchematics";
import { stateNotes } from "./catalog";
import { routeGraph } from "../utils/graphRouting";
import {bindGraphPorts,npuPorts} from "../utils/graphPorts";
import {traceEdgeId} from "../utils/traceGraph";

export type GraphPage="overview"|"flow"|"system"|"ip"|"state"|"memory";
export interface Graph { items:GraphItem[]; links:GraphLink[] }
export interface Hierarchy {
  id:string; full:Graph; compact:Record<string,Partial<GraphItem>>;
  aliases?:Record<string,string>;
}
const rtl="graduation_project/rtl/";
const evidence=(module:string,line=1)=>[{path:rtl+module+".sv",line}];
const box=(id:string,title:string,x:number,y:number,w:number,h:number,parentId?:string,kind="event",module?:string):GraphItem=>({
  id,title,x,y,width:w,height:h,parentId,kind,module,group:true,visual:"container",tag:"逻辑功能分区 · 非独立 RTL 实例",evidence:module?evidence(module):undefined,
});
const node=(id:string,title:string,module:string|undefined,x:number,y:number,parentId?:string,kind="event",subtitle="",visual="rtl"):GraphItem=>({
  id,title,module,x,y,parentId,kind,subtitle,visual,width:260,height:245,
  tag:module?module+".sv":"数据 / 系统对象",evidence:module?evidence(module):undefined,
});
const wire=(source:string,target:string,label:string,kind="event",description?:string):GraphLink=>({source,target,label,kind,description});

// One canonical processing hierarchy. Overview, flow, IP, previews and both
// projections retain these stable node identities, ownership and source evidence.
function processing(native:boolean):Graph {
  const items:GraphItem[]=[
    {...box("ipgroup","FPGA Preprocessing IP",310,0,2940,1510,undefined,"event","efhi_preprocess_top"),tag:"efhi_preprocess_top · PL 100 MHz",preview:"ip"},
    {...box("eventpath","DVS Processing",30,100,2870,700,"ipgroup"),preview:"dvs"},
    {...box("voxel","Voxelization / Scratch Access",365,80,1110,555,"eventpath"),preview:"voxel"},
    {...box("quantization","Absmax / INT8 Output",1550,80,1280,555,"eventpath","event","absmax_quant"),preview:"quantization"},
    {...box("apspath","APS Processing",30,880,2870,450,"ipgroup","aps","ldr_path"),preview:"aps"},
    node("dvs","DVS Event2D",undefined,0,230,undefined,"event","1280 × 720 坐标 · N 条事件\n16 B/event · 16N B\nPS DDR 输入缓冲","events"),
    node("aps","APS BGR888",undefined,0,1090,undefined,"aps","2160 × 3840 × 3 · UINT8\n24,883,200 B · 24.8832 MB\nPS DDR 输入缓冲","image"),
    {...node("evt_reader","Event Reader / Window / ROI","evt_reader",35,170,"eventpath","event","128-bit Event2D → 局部 x/y/p/Δt\nu_evt_reader · 半开窗 / ROI"),preview:"dvs"},
    {...node("q12_weight","Q12 Weight","q12_weight",30,105,"voxel","event","u_q12 · B=28 倒数乘法\nbin_L · w_L[12:0] · w_R[11:0]","arithmetic"),algorithm:"q12",math:"w_L+w_R=4096"},
    {...node("accum_engine","Voxel Accumulation","accum_engine",400,105,"voxel","event","g_eng[ge].u_eng · 默认4引擎\n相邻2 bins · INT32 饱和 RMW"),algorithm:"voxel"},
    {...node("scratch","Q12 Scratch A / B",undefined,950,1660,undefined,"scratch",(native?"物理 PL DDR · native UI":"物理 PS DDR · AXI4")+"\n600 × 800 × 5 · INT32\n9,600,000 B/面 · 外部存储访问","memory"),tag:"芯片外 DDR · 逻辑地址映射",preview:"scratch"},
    {...node("absmax_quant","Absmax Scan · Pass 1","absmax_quant",30,105,"quantization","event","u_absmax_quant 内扫描逻辑\nINT32 全局最大绝对值 M","arithmetic"),math:"M=\\max_i|V_i|",algorithm:"absmax"},
    {...node("quant_core","Quantization · Pass 2","quant_core",455,105,"quantization","event","g_q[].u_q × 8\n重新读取 INT32 · M / k127\n3拍流水 · tie-even / clip","arithmetic"),algorithm:"quant"},
    {...node("event-pack","Event Output Packing","absmax_quant",905,105,"quantization","event","父模块内输出打包逻辑\nINT8 → 256-bit AXI 写回"),tag:"absmax_quant 内部代码 · 非子实例"},
    node("aps-read","Source ROI Rows / MM2S","axi_datamover_mm2s",35,100,"apspath","aps","M_AXI_APS → 256-bit AXIS\nROI所需1800源行 · 整行读","dma"),
    {...node("resize","3 × 3 Area Average","ldr_path",520,100,"apspath","aps","u_ldr 内逻辑 · 三行缓冲\n(Σ9+4) × 1821 >> 14","image"),algorithm:"resize",preview:"resize"},
    node("aps-roi","720P ROI Mapping","ldr_path",1050,100,"apspath","aps","1280 × 720 逻辑坐标\nROI [240,1040) × [60,660)\n完整720P中间帧不写 DDR","image"),
    node("aps-rgb","BGR → RGB","ldr_path",1580,100,"apspath","aps","UINT8 · 3 channels\n按 INPUT_BGR 换色序 · 无 gamma","image"),
    node("ldr_path","LDR Output Packing","ldr_path",2110,100,"apspath","aps","u_ldr 内部逻辑\n32B打包 → AXI 写回","image"),
    node("event","Event INT8 Tensor",undefined,3350,350,undefined,"event","600 × 800 × 5 · INT8 / HWC\n2,400,000 B · 2.4 MB\nPS DDR 输出缓冲","tensor"),
    node("ldr","LDR UINT8 Tensor",undefined,3350,1100,undefined,"aps","600 × 800 × 3 · RGB / HWC\n1,440,000 B · 1.44 MB\nPS DDR 输出缓冲","tensor"),
    {...node("npu","NPU / HDR Network",undefined,3780,700,undefined,"output","接收双路张量 · 下游 HDR 重建\n工程不含完整 NPU 实现\n连线仅为消费关系，非物理接口","npu"),tag:"工程外部系统",ports:npuPorts},
    {...node("control","Control / AXI-Lite","ctrl_regs_axi_lite",100,1360,"ipgroup","control","配置窗口、FLAGS、地址与状态\nSTART 启动 APS；与 DVS 可重叠"),height:130,compact:true},
    {...node("scratch_clear","Scratch Clear","scratch_clear",1560,1360,"ipgroup","scratch","u_clear · 每窗 scratch 零写\n不把 np.zeros 当真实DDR清零"),height:130,compact:true},
  ];
  const links=[
    wire("dvs","evt_reader","Event2D · 128-bit"),wire("evt_reader","q12_weight","局部坐标 / Δt"),
    wire("q12_weight","accum_engine","bin_L / w_L / w_R"),
    {...wire("accum_engine","scratch","RMW 读旧值 / 写新值","scratch"),bidirectional:true},
    wire("scratch","absmax_quant","Pass 1 · INT32 扫描","scratch"),
    wire("absmax_quant","quant_core","全局 M / k127","control"),
    wire("scratch","quant_core","Pass 2 · INT32 重读","scratch"),
    wire("quant_core","event-pack","INT8 samples"),wire("event-pack","event","HWC · 2.4 MB"),
    wire("aps","aps-read","BGR888 · 24.8832 MB","aps"),wire("aps-read","resize","AXIS · 256-bit","aps"),
    wire("resize","aps-roi","720P逻辑坐标","aps"),wire("aps-roi","aps-rgb","ROI · 600×800×3","aps"),
    wire("aps-rgb","ldr_path","RGB UINT8","aps"),wire("ldr_path","ldr","HWC · 1.44 MB","aps"),
    {...wire("event","npu","Event tensor"),targetHandle:"event-input"}, {...wire("ldr","npu","LDR tensor","aps"),targetHandle:"ldr-input"},
    wire("control","evt_reader","配置 / START","control"),wire("scratch_clear","scratch","CLEAR 零写","scratch"),
  ];
  return {items:items.map(n=>({...n,scratchNative:native})),links};
}
function processingHierarchy(page:GraphPage,native:boolean):Hierarchy {
  const full=processing(native);
  const common:Record<string,Partial<GraphItem>>={
    ipgroup:{x:290,y:0,width:620,height:655},
    eventpath:{x:25,y:95,width:570,height:225,group:false,visual:"arithmetic",compact:true,subtitle:"Window / ROI → Voxelization\nAbsmax → Quantization",tag:"完整 DVS 通路 · 悬浮预览"},
    apspath:{x:25,y:375,width:570,height:225,group:false,visual:"image",compact:true,subtitle:"Source Read → 3×3 Resize → ROI\nBGR → RGB → Output",tag:"完整 APS 通路 · 悬浮预览"},
    dvs:{x:0,y:100,width:230,height:220,compact:true},
    aps:{x:0,y:380,width:230,height:220,compact:true},
    event:{x:1000,y:100,width:235,height:220,compact:true},
    ldr:{x:1000,y:380,width:235,height:220,compact:true},
    npu:{x:1330,y:245,width:245,height:250,compact:true},
  };
  if(page==="ip"){
    // Same complete pipeline, additionally retain the control and scratch regions.
    common.ipgroup.height=900;
    common.control={x:25,y:690,width:250,height:160,compact:true};
    common.scratch_clear={x:315,y:690,width:280,height:160,compact:true};
  }
  if(page==="flow"){
    Object.assign(common,{
      ipgroup:{x:290,y:0,width:1340,height:860},
      eventpath:{x:25,y:85,width:1290,height:330,group:true,subtitle:undefined,tag:"完整 DVS 数据流"},
      apspath:{x:25,y:465,width:1290,height:330,group:true,subtitle:undefined,tag:"完整 APS 数据流"},
      evt_reader:{x:30,y:80,width:270,height:220,compact:true},
      voxel:{x:450,y:80,width:310,height:220,group:false,visual:"arithmetic",subtitle:"Q12权重 → INT32累加\nScratch 9.6 MB/面",preview:"voxel",compact:true},
      quantization:{x:900,y:80,width:340,height:220,group:false,visual:"arithmetic",subtitle:"全局 M → 重新读取 → INT8\nAbsmax / quant_core",preview:"quantization",compact:true},
      "aps-read":{x:30,y:80,width:270,height:220,compact:true},
      resize:{x:450,y:80,width:310,height:220,compact:true},
      ldr_path:{x:900,y:80,width:340,height:220,subtitle:"ROI → RGB → 32B Output\nldr_path 内部逻辑",compact:true},
      dvs:{x:0,y:165,width:230,height:220,compact:true},aps:{x:0,y:550,width:230,height:220,compact:true},
      event:{x:1720,y:165,width:245,height:220,compact:true},ldr:{x:1720,y:550,width:245,height:220,compact:true},
      npu:{x:2080,y:350,width:245,height:250,compact:true},
    });
    return {id:page,full,compact:common,aliases:{"aps-roi":"ldr_path","aps-rgb":"ldr_path",scratch:"voxel"}};
  }
  return {id:page,full,compact:common,aliases:{scratch:"eventpath"}};
}
function hardwareHierarchy(page:GraphPage,native:boolean):Hierarchy {
  const original=systemGraph(native);
  const full:Graph={items:original.items.map(n=>({...n,scratchNative:native,preview:n.id==="ps-region"?"ps":n.id==="pl-region"?"pl":n.id==="ip-region"?"ip":n.id==="ddr"||n.id==="plddr"?"scratch":undefined,evidence:n.module?evidence(n.module):[{path:"graduation_project/scripts/add_dm_axim.tcl",line:73}]})),
    links:original.links.map(e=>({...e,points:undefined,labelX:undefined,labelY:undefined,sourceHandle:undefined,targetHandle:undefined}))};
  const positions:Record<string,[number,number,number,number]>={
    soc:[400,0,2220,native?2080:1800],"ps-region":[40,100,2140,410],"pl-region":[40,650,2140,native?1370:1080],
    ps:[40,100,300,245],hpm:[550,100,300,245],hp0:[1090,100,300,245],psddrc:[1620,100,300,245],
    ctrlsc:[40,100,280,245],datasc:[40,490,280,255],"ip-region":[430,100,1650,native?880:570],
    ctrl_regs_axi_lite:[40,100,280,245],dmev:[440,100,280,245],dmaps:[840,100,280,245],mainaxi:[1240,100,280,245],
    "scratch-route":[40,510,280,245],ui_async_bridge:[460,440,1150,390],"cdc-fifos":[40,100,360,245],mig_ui_master:[680,100,340,245],
    "vendor-mig":[1580,1080,300,245],ddr:[0,160,290,native?465:570],plddr:[2780,1740,310,310],
  };
  for(const n of full.items){const p=positions[n.id];if(p)[n.x,n.y,n.width,n.height]=p;}
  full.items.find(n=>n.id==="pl-region")!.tag=native?"PL0 · 100 MHz / MIG UI · 300 MHz":"PL0 · 100 MHz · AXI 单时钟路径";
  // Clock/reset are relationships from the actual incremental BD scripts; the
  // separate local-bus CDC remains inside the custom IP boundary.
  full.items.push({...node("clock-reset","PL0 Clock / Reset",undefined,40,native?1070:780,"pl-region","clock",native?"100 MHz · proc_sys_reset\nUI clock由MIG提供 · 300 MHz":"100 MHz · proc_sys_reset\nAXI 单时钟路径 · 无 native UI","ip"),width:300,height:190,evidence:[{path:"graduation_project/scripts/create_project.tcl",line:105}]});
  full.links.push(wire("clock-reset","ctrl_regs_axi_lite","PL0 clock / reset","clock"));
  const compact:Hierarchy["compact"]={
    soc:{x:340,y:0,width:1240,height:native?1090:920},"ps-region":{x:30,y:80,width:1180,height:300},
    ps:{x:30,y:75,width:340,height:195,compact:true},psddrc:{x:770,y:75,width:350,height:195,compact:true},
    "pl-region":{x:30,y:490,width:1180,height:native?560:370},
    ctrlsc:{x:25,y:85,width:245,height:195,compact:true},datasc:{x:880,y:85,width:265,height:210,compact:true},
    "ip-region":{x:350,y:85,width:450,height:210,group:false,visual:"ip",compact:true,subtitle:"双路读取 / 预处理 / 写回\nM_AXI / M_AXI_EV / M_AXI_APS",preview:"ip"},
    ddr:{x:0,y:155,width:260,height:native?420:520,compact:true},
    "vendor-mig":{x:770,y:345,width:320,height:200,compact:true},
    plddr:{x:1690,y:855,width:280,height:300,compact:true},
  };
  return {id:page+"-"+native,full,compact,aliases:{hpm:"ps",hp0:"psddrc"}};
}
export function stateHierarchy():Hierarchy {
  const names=["T_IDLE","T_CLEAR","T_EVT","T_SCANQUANT","T_LDR","T_DRAIN","T_DONE"];
  const items:GraphItem[]=[box("task-fsm","efhi_preprocess_top · Task FSM",0,0,2620,690,undefined,"control","efhi_preprocess_top")];
  names.forEach((name,i)=>items.push({...node(name,name,"efhi_preprocess_top",30+i*370,120,"task-fsm","control",stateNotes[name],"ip"),width:300,height:285,tag:"真实状态 · 非独立 RTL 子模块"}));
  const links=[wire("T_IDLE","T_CLEAR","start && clear_en","control"),wire("T_IDLE","T_EVT","start && !clear_en","control"),
    wire("T_CLEAR","T_EVT","clear done + drain","control"),wire("T_EVT","T_SCANQUANT","ev_done","control"),
    wire("T_SCANQUANT","T_LDR","quant_done","control"),wire("T_LDR","T_DRAIN","ldr_done / disable","control"),
    wire("T_DRAIN","T_DONE","drain_ok && !abort","control"),wire("T_DONE","T_IDLE","next cycle","control"),
    wire("T_DRAIN","T_IDLE","drain_ok && abort","control")];
  for(const name of names.filter(n=>n!=="T_DRAIN"))links.push(wire(name,"T_DRAIN","ABORT / SOFT_RESET","irq","顶层优先级分支，非独立T_ABORT或T_ERROR状态"));
  const compact:Hierarchy["compact"]={"task-fsm":{width:2620,height:410}};
  names.forEach((name,i)=>compact[name]={x:30+i*370,y:100,width:300,height:240,subtitle:stateNotes[name].split("；")[0],compact:true});
  return {id:"state",full:{items,links},compact};
}
export function hierarchy(page:GraphPage,native=false):Hierarchy {
  return page==="system"||page==="memory"?hardwareHierarchy(page,native):page==="state"?stateHierarchy():processingHierarchy(page,native);
}
export function projectHierarchy(model:Hierarchy,level:1|2,route=true):Graph {
  const selected=level===2?model.full.items.map(n=>({...n})):model.full.items.filter(n=>model.compact[n.id]).map(n=>({...n,...model.compact[n.id]}));
  const ids=new Set(selected.map(n=>n.id));
  const representative=(id:string):string|undefined=>{
    if(ids.has(id))return id;
    if(model.aliases?.[id]&&ids.has(model.aliases[id]))return model.aliases[id];
    const p=model.full.items.find(n=>n.id===id)?.parentId;
    return p?representative(p):undefined;
  };
  const links:GraphLink[]=[];const seen=new Set<string>();
  for(const e of model.full.links){
    const source=representative(e.source),target=representative(e.target);
    if(!source||!target||source===target)continue;
    const ancestor=(id:string,p:string):boolean=>{const n=selected.find(n=>n.id===id);return !!n?.parentId&&(n.parentId===p||ancestor(n.parentId,p));};
    if(level===1&&(ancestor(target,source)||ancestor(source,target)))continue;
    const key=source+"|"+target+"|"+e.kind;
    if(level===1&&seen.has(key)){links.find(l=>l.source===source&&l.target===target&&l.kind===e.kind)?.traceIds?.push(traceEdgeId(e));continue;}seen.add(key);
    links.push({...e,source,target,traceIds:[traceEdgeId(e)],logicalSource:e.source,logicalTarget:e.target,points:undefined,labelX:undefined,labelY:undefined});
  }
  const bound=bindGraphPorts(selected,links);
  return {items:bound.items,links:route?routeGraph(bound.items,bound.links):bound.links};
}
export function internalHierarchy(module:string):Hierarchy|null {
  const scheme=moduleSchematic(module);if(!scheme)return null;
  const leaves=scheme.items.filter(n=>!n.group);
  const grouped=scheme.items.some(n=>n.group);
  const width=grouped?1460:leaves.length*370+80, height=grouped?950:520;
  const full:Graph={items:[{...box("internal-root",module,320,0,width,height,undefined,"event",module),tag:"Level 3 · 教学原理 / 源码映射"}],links:[]};
  full.items.push({...node("internal-in","Input / Configuration",undefined,0,135,undefined,"event","实际端口/参数见Inspector\n数据位宽以当前 RTL 为准","ip"),width:250,height:220});
  scheme.items.forEach((n,i)=>full.items.push(grouped?{...n,parentId:n.parentId??"internal-root",x:n.x+(n.parentId?0:40),y:n.y+(n.parentId?0:100),evidence:evidence(module)}:{...n,parentId:"internal-root",x:40+i*370,y:115,width:285,height:290,evidence:evidence(module)}));
  full.items.push({...node("internal-out","Output / Status",undefined,width+450,135,undefined,"output","数据 / valid / 状态\n不代表新增RTL子实例","tensor"),width:250,height:220});
  full.links=[wire("internal-in",leaves[0].id,"输入 / 配置"),...scheme.links.map(e=>({...e,points:undefined,labelX:undefined,labelY:undefined})),wire(leaves.at(-1)!.id,"internal-out","输出 / 完成")];
  return {id:"internal-"+module,full,compact:{
    "internal-in":{x:0,y:100},"internal-root":{x:370,y:100,width:430,height:270,group:false,visual:"arithmetic",subtitle:"完整算法处理 · 展开内部步骤",compact:true},
    "internal-out":{x:920,y:100},
  }};
}
export function previewGraph(item:GraphItem):Graph|null {
  const native=item.scratchNative??false;
  const key=item.preview??(item.id==="dvs"?"dvs":item.id==="aps"?"aps":undefined);
  if(key==="dvs"||key==="aps"||key==="voxel"||key==="quantization"){
    const model=processingHierarchy("flow",native);
    const keep=(n:GraphItem):boolean=>{
      if(key==="aps")return n.kind==="aps"||n.id==="apspath"||n.id==="aps"||n.id==="ldr";
      if(key==="voxel")return ["voxel","q12_weight","accum_engine","scratch","evt_reader"].includes(n.id);
      if(key==="quantization")return ["scratch","quantization","absmax_quant","quant_core","event-pack","event"].includes(n.id);
      return !["ipgroup","apspath","aps","ldr","npu","control","scratch_clear"].includes(n.id)&&n.kind!=="aps";
    };
    const graph=projectHierarchy(model,2,false),items=graph.items.filter(keep).map(n=>{const p=absolutePosition(n,graph.items);return{...n,parentId:undefined,x:p.x,y:p.y};});
    return {items,links:graph.links.filter(e=>items.some(n=>n.id===e.source)&&items.some(n=>n.id===e.target))};
  }
  if(key==="ip")return projectHierarchy(hierarchy("ip",native),2,false);
  if(key==="ps"||key==="pl"||key==="scratch")return projectHierarchy(hierarchy("system",native),2,false);
  if(item.visual==="dma"||/datamover|smartconnect|vendor-mig|psddrc|ctrlsc|datasc|hpm|hp0/i.test(item.id+" "+item.module)) {
    const graph=projectHierarchy(hierarchy("system",native),2,false);
    const id=graph.items.find(n=>n.id===item.id)?.id??(item.visual==="dma"?(item.kind==="aps"?"dmaps":"dmev"):"vendor-mig");
    const neighbors=new Set([id,...graph.links.filter(e=>e.source===id||e.target===id).flatMap(e=>[e.source,e.target])]);
    return {items:graph.items.filter(n=>neighbors.has(n.id)),links:graph.links.filter(e=>neighbors.has(e.source)&&neighbors.has(e.target))};
  }
  if(item.module)return internalHierarchy(item.module)?.full??null;
  return null;
}
function absolutePosition(n:GraphItem,items:GraphItem[]):{x:number;y:number}{
  const parent=items.find(p=>p.id===n.parentId),p=parent?absolutePosition(parent,items):{x:0,y:0};
  return{x:p.x+n.x,y:p.y+n.y};
}
