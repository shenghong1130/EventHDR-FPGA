import { test, expect } from '@playwright/test';
import fs from 'node:fs';
import path from 'node:path';

const routes = [
  ['/', '项目总览'], ['/flow', '数据流可视化'], ['/system', 'PS / PL 系统架构'],
  ['/ip', 'FPGA IP 内部架构'], ['/rtl', 'RTL 模块浏览器'], ['/algorithms', '算法实验室'],
  ['/data', '实际数据浏览器'], ['/memory', '访存与通信实验'],
  ['/verification', '仿真与验证'], ['/performance', '性能分析与预算'], ['/project', '项目目录与文档'],
];

for (const [url, title] of routes) {
  test(`页面渲染与运行时检查 ${url}`, async ({ page }) => {
    const errors: string[] = [];
    page.on('pageerror', error => errors.push(error.message));
    await page.goto(url);
    await expect(page.locator('main h1').first()).toHaveText(title);
    await expect(page.getByText('页面遇到错误', { exact: true })).toHaveCount(0);
    await expect(page.getByText('????', { exact: true })).toHaveCount(0);
    expect(errors).toEqual([]);
  });
}

test('系统单双 DDR 与寄存器搜索', async ({ page }) => {
  await page.goto('/system');
  await page.getByRole('button', { name: '单 DDR · SCRATCH_NATIVE=0', exact: true }).click();
  await expect(page.locator('.diagram-shell').first().getByText('PS DDR / Scratch', { exact: true })).toBeVisible();
  await page.getByRole('button', { name: '双 DDR · SCRATCH_NATIVE=1', exact: true }).click();
  await expect(page.locator('.diagram-shell').first().getByText('PL DDR4 / Scratch', { exact: true })).toBeVisible();
  await page.getByRole('textbox', { name: '搜索寄存器' }).fill('REG_WINDOW_US');
  await expect(page.locator('tbody tr')).toHaveCount(1);
  await expect(page.locator('tbody')).toContainText('0x018');
});

test('数据流播放、单步、APS 切换与节点不重叠', async ({ page }) => {
  await page.goto('/flow');
  const graph=page.locator('[data-graph-level="2"]').first();
  await graph.getByRole('button',{name:'动态演示',exact:true}).click();
  await graph.getByLabel('下一步').click();
  await expect(graph.locator('.trace-step-details')).toHaveAttribute('data-trace-step','dvs-decode');
  await graph.getByRole('button',{name:'重置',exact:true}).click();
  await graph.getByLabel('演示速度').selectOption('4');
  await graph.getByLabel('播放演示').click();
  await expect(graph.locator('.trace-step-details')).toHaveAttribute('data-trace-step','event-ready');
  await expect(graph.getByLabel('播放演示')).toBeDisabled();
  await expect.poll(async()=>{
    const a=(await graph.locator('.react-flow__node[data-id="event"]').boundingBox())!,b=(await graph.locator('.flow-canvas').boundingBox())!;
    return a.x>=b.x&&a.x+a.width<=b.x+b.width&&a.y>=b.y&&a.y+a.height<=b.y+b.height;
  }).toBe(true);
  await page.getByRole('button', { name: 'APS 图像通路', exact: true }).click();
  await expect(page.locator('.stage-detail h3')).toHaveText('APS BGR888');
  const overlap = await page.locator('.flow-teaching-view .react-flow__node').evaluateAll(nodes => {
    const rectangles = nodes.map(n => n.getBoundingClientRect());
    const pairs: number[][] = [];
    rectangles.forEach((a,i) => rectangles.slice(i+1).forEach((b,j) => {
      if(a.left < b.right-1 && a.right > b.left+1 && a.top < b.bottom-1 && a.bottom > b.top+1) pairs.push([i,j+i+1]);
    }));
    return pairs;
  });
  expect(overlap).toEqual([]);
});

test('实际实例分组、宏配置和真实端口', async ({ page }) => {
  await page.goto('/ip');
  await page.getByRole('button', { name: '顶层实例关系', exact: true }).click();
  await expect(page.getByLabel('实例宏配置')).toHaveValue('default');
  await expect(page.locator('.diagram-shell').first().locator('.react-flow__node')).toHaveCount(5);
  await page.getByRole('button', { name: '下一组子实例', exact: true }).click();
  await expect(page.locator('.diagram-shell').first()).toContainText('u_absmax_quant');
  await page.getByLabel('实例宏配置').selectOption('serial');
  await expect(page.getByRole('button', { name: '上一组子实例', exact: true })).toBeDisabled();
  await page.goto('/rtl?module=absmax_quant');
  await expect(page.locator('.module-summary h2')).toHaveText('absmax_quant');
  await expect(page.getByRole('heading', { name: '26 个端口' })).toBeVisible();
  await expect(page.locator('.rtl-content')).toContainText('[DATA_W-1:0]');
  await page.goto('/rtl?module=axi_master_mux_multi');
  await page.getByRole('link',{name:'outstanding',exact:true}).first().click();
  await expect(page.locator('main h1').first()).toHaveText('访存与通信实验');
});

test('Q12、ROI、Event2D 与其余算法均可渲染', async ({ page }) => {
  for(const id of ['event2d','window','roi','q12','voxel','rmw','absmax','quant','resize','layout']) {
    await page.goto('/algorithms?lab='+id);
    await expect(page.locator('.lab-nav button.active')).toHaveCount(1);
    await expect(page.getByText('页面遇到错误', { exact: true })).toHaveCount(0);
  }
  await page.goto('/algorithms?lab=q12');
  await expect(page.locator('.result-grid')).toContainText('5120');
  await page.getByRole('spinbutton', { name: 'dt / µs', exact: true }).fill('5000');
  await expect(page.locator('.result-grid')).toContainText('8192');
  await page.goto('/algorithms?lab=roi');
  await page.getByRole('spinbutton', { name: '原始 x', exact: true }).fill('1040');
  await expect(page.locator('.calculated')).toContainText('丢弃');
  await page.goto('/algorithms?lab=event2d');
  await page.getByRole('textbox', { name: 'Event2D 十六进制' }).fill('00 00 00 00 00 00 00 00 ff ff ff ff ff ff ff ff');
  await expect(page.locator('.result-grid')).toContainText('18446744073709551615');
});

test('真实采样、五通道与 Golden 不一致可见', async ({ page }) => {
  await page.goto('/data');
  await expect(page.getByLabel('事件时间滑块')).toBeVisible();
  await expect(page.locator('.main-content')).toContainText('649,764');
  await page.getByRole('button', { name: 'Voxel / INT8', exact: true }).click();
  await expect(page.getByRole('img', { name: '五通道张量热图' })).toBeVisible();
  await page.getByRole('button', { name: 'bin 4', exact: true }).click();
  await expect(page.locator('.selected-event')).toContainText(', 4)');
  await page.getByRole('button', { name: '文件与校验', exact: true }).click();
  await expect(page.locator('.main-content')).toContainText('大小不符 / 哈希不符');
  const datasets=JSON.parse(fs.readFileSync(path.resolve('public/generated/preview-index.json'),'utf-8'));
  await page.getByLabel('选择数据集').selectOption(datasets.find((d:{name:string})=>d.name==='gold_4k').id);
  await page.getByRole('button', { name: 'APS 图像', exact: true }).click();
  await expect(page.getByRole('img', { name: '实际 APS 图像缩略图' })).toBeVisible();
});

test('全局搜索、源码高亮与指定行', async ({ page }) => {
  await page.goto('/');
  await page.getByRole('button', { name: '搜索工程… Ctrl K' }).click();
  await page.getByRole('textbox', { name: '全局搜索内容' }).fill('REG_WINDOW_US');
  await page.locator('.search-results button').first().click();
  const dialog=page.getByRole('dialog',{name:'只读源码浏览器'});
  await expect(dialog).toBeVisible();
  await expect(dialog).toContainText('efhi_preprocess_defs.svh');
  await page.getByRole('spinbutton',{name:'跳转行号'}).fill('65');
  await expect(page.locator('.code-line.active')).toHaveAttribute('data-line','65');
  await page.getByRole('button',{name:'关闭源码'}).click();
  await page.getByRole('button',{name:'切换主题'}).click();
  await expect(page.locator('html')).toHaveAttribute('data-theme','dark');
  await page.reload();
  await expect(page.locator('html')).toHaveAttribute('data-theme','dark');
});

test('Markdown 目录、KaTeX 与 Mermaid 文档', async ({ page }) => {
  const errors:string[]=[];page.on('pageerror',e=>errors.push(e.message));
  await page.goto('/project');
  await page.getByRole('textbox',{name:'项目文件搜索'}).fill('01_EventHDR');
  await page.locator('.tree-file').first().click();
  await expect(page.locator('.markdown h1')).toContainText('学习笔记 01');
  await expect(page.locator('.markdown table').first()).toBeVisible();
  await expect(page.locator('.mermaid svg').first()).toBeAttached({timeout:30000});
  await expect(page.locator('.katex').first()).toBeAttached();
  expect(errors).toEqual([]);
});

test('小屏不出现页面横向溢出', async ({ page }) => {
  await page.setViewportSize({width:390,height:844});
  for(const url of ['/','/data','/memory']) {
    await page.goto(url);
    await expect(page.locator('main h1').first()).toBeVisible();
    const size=await page.evaluate(()=>({width:document.documentElement.clientWidth,scroll:document.documentElement.scrollWidth}));
    expect(size.scroll).toBeLessThanOrEqual(size.width+1);
  }
});

test('主要框图的连线不穿越无关节点', async ({ page }) => {
  fs.mkdirSync('test-results/views', { recursive: true });
  for (const url of ['/', '/flow', '/system', '/ip', '/rtl?module=absmax_quant']) {
    await page.goto(url);
    await expect(page.locator('.react-flow__node').first()).toBeVisible();
    const crossings=await page.locator('.diagram-shell').evaluateAll(shells=>shells.flatMap((shell,diagram)=>{
      const nodes=Array.from(shell.querySelectorAll('.react-flow__node')).filter(n=>!n.querySelector('.diagram-group')).map(n=>({id:n.getAttribute('data-id'),rect:n.getBoundingClientRect()}));
      const problems:string[]=[];
      for(const edge of shell.querySelectorAll('.react-flow__edge')) {
        const label=edge.getAttribute('aria-label')??'';
        const path=edge.querySelector<SVGPathElement>('.react-flow__edge-path');
        if(!path)continue;
        const endpoints=label.match(/Edge from (.+) to (.+)/);
        if(!endpoints)continue;
        const matrix=path.getScreenCTM();if(!matrix)continue;
        const length=path.getTotalLength();
        for(let distance=0;distance<length;distance+=Math.max(2,length/150)){
          const local=path.getPointAtLength(distance),point=new DOMPoint(local.x,local.y).matrixTransform(matrix);
          for(const n of nodes){
            if(n.id===endpoints[1]||n.id===endpoints[2])continue;
            if(point.x>n.rect.left+4&&point.x<n.rect.right-4&&point.y>n.rect.top+4&&point.y<n.rect.bottom-4){
              problems.push(`diagram ${diagram}: ${label} crosses ${n.id}`);break;
            }
          }
        }
      }
      return [...new Set(problems)];
    }));
    expect(crossings, url).toEqual([]);
    if(url==='/flow')await page.screenshot({path:'test-results/views/data-flow.png'});
    if(url==='/')await page.screenshot({path:'test-results/views/overview.png'});
  }
});

test('AXI READY 反压与 Outstanding 动画单步', async ({ page }) => {
  await page.goto('/memory');
  await page.getByRole('spinbutton',{name:'READY 开始周期',exact:true}).fill('9');
  await expect(page.locator('.calculated').first()).toContainText('9');
  await page.getByRole('button',{name:'单步',exact:true}).click();
  await expect(page.locator('.request-queue .inflight')).toHaveCount(2);
  await page.getByRole('button',{name:'重置',exact:true}).click();
  await expect(page.locator('.request-queue .inflight')).toHaveCount(1);
});

test('性能计算与接受事件数量上界', async ({ page }) => {
  await page.goto('/performance');
  await page.getByRole('spinbutton',{name:'主时钟 / MHz',exact:true}).fill('200');
  await expect(page.locator('.result-grid').first()).toContainText('20.950 ms');
  await page.getByRole('spinbutton',{name:'读取记录 N（全帧或切窗）',exact:true}).fill('100');
  await expect(page.getByRole('spinbutton',{name:'ROI 内接受事件 R',exact:true})).toHaveValue('100');
});

test('浏览器本地逐字节比较', async ({ page }) => {
  await page.goto('/verification');
  await page.getByText('手动逐字节比较两个输出文件（浏览器本地）',{exact:true}).click();
  await page.getByLabel('选择 Golden 文件').setInputFiles({name:'golden.bin',mimeType:'application/octet-stream',buffer:Buffer.from([0,1,127,128,255])});
  await page.getByLabel('选择待比较文件').setInputFiles({name:'output.bin',mimeType:'application/octet-stream',buffer:Buffer.from([0,1,127,128,255])});
  await page.getByRole('button',{name:'逐字节比较',exact:true}).click();
  await expect(page.locator('details pre')).toContainText('PASS：5 字节完全一致');
  await page.getByLabel('选择待比较文件').setInputFiles({name:'output.bin',mimeType:'application/octet-stream',buffer:Buffer.from([0,1,126,128,255])});
  await page.getByRole('button',{name:'逐字节比较',exact:true}).click();
  await expect(page.locator('details pre')).toContainText('FAIL：1 个不同/缺失字节');
});
