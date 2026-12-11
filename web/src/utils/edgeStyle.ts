export const edgeColors:Record<string,string>={event:'#168f89',aps:'#ce8b30',control:'#9370cc',scratch:'#6689ce',clock:'#a8779b',irq:'#cf6b87',axi:'#408cad',output:'#4eaf9d'};
export const edgeStyle={width:1.75,highlightWidth:2,arrowLength:9,arrowHeight:8,labelGap:8,labelFontSize:12,labelLineHeight:16};
export const edgeDash=(kind?:string)=>kind==='control'?'7 4':kind==='clock'?'2 5':kind==='irq'?'4 3':undefined;
export const markerId=(prefix:string,kind='event')=>prefix+'-'+(edgeColors[kind]?kind:'event');
