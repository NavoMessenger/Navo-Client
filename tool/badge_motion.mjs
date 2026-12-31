// Navo original vector compositions. One immutable timeline for Flutter, Web,
// Mini App and the public NFT renderer. Only the "mark" layer accepts artwork.
import {writeFileSync} from 'node:fs';
const catalog = {
  glow:['流光','Gleam'], bounce:['Q 弹','Bounce'], float:['悬浮','Float'], party:['庆祝','Celebrate'],
  ice:['水晶','Prism'], flame:['烈焰','Fire'], pulse:['心动','Heartbeat'], sky:['星空','Galaxy'],
  gold:['黄金','Gold'], magic:['魔法','Magic'], compass:['航海罗盘','Compass'], chest:['宝箱','Treasure'],
  crown:['皇冠','Crown'], trophy:['奖杯','Trophy'], coin:['金币','Coin'], orb:['水晶球','Crystal ball'],
  rocket:['火箭','Rocket'], stamp:['纪念邮票','Postage stamp']
};
const save = (name,data) => writeFileSync(new URL('../assets/badge_motion/'+name+'.json',import.meta.url),JSON.stringify(data)+'\n');
save('catalog',catalog);
const val=k=>({a:0,k});
const seq=(...pts)=>({a:1,k:pts.map(([t,...s],i)=>({t,s,...(i+1<pts.length?{e:pts[i+1].slice(1),o:{x:0.32,y:0},i:{x:0.66,y:1}}:{})}))});
const move=(...pts)=>seq(...pts.map(([t,x,y])=>[t,x,y,0]));
const zoom=(...pts)=>seq(...pts.map(([t,x,y=x])=>[t,x,y,100]));
const rgb=c=>val(c.match(/../g).map(x=>parseInt(x,16)/255).concat(1));
const sun='FFC85C',honey='D8842A',cream='FFF3BB',ink='12274C',cyan='63E4EF',white='FFFFFF',rose='FF656D',sea='245796',purple='9D8EFF';
const hue=['52D8FF','FF6F9E','FDB854','A291FF','68EABD'];
const circle=(r,x=0,y=0,h=r)=>({ty:'el',d:1,p:val([x,y]),s:val([2*r,2*h])});
const rect=(w,h,r=0,x=0,y=0)=>({ty:'rc',p:val([x,y]),s:val([w,h]),r:val(r)});
function poly(...xy){
 const v=[]; for(let i=0;i<xy.length;i+=2)v.push(xy.slice(i,i+2));
 const z=v.map(()=>[0,0]); return {ty:'sh',ks:val({v,i:z,o:z,c:true})};
}
function star(r,n=4,k=.32){
 const xy=[];for(let i=0;i<n*2;i++){
  const a=i*Math.PI/n,b=i%2?r*k:r;xy.push(+(Math.sin(a)*b).toFixed(2),+(-Math.cos(a)*b).toFixed(2));
 }return poly(...xy);
}
const paint=(shape,col,width=0)=>({ty:'gr',it:[...(Array.isArray(shape)?shape:[shape]),
 width?{ty:'st',c:rgb(col),w:val(width),o:val(100),lc:2,lj:2}:{ty:'fl',c:rgb(col),o:val(100),r:1},
 {ty:'tr',p:val([0,0]),a:val([0,0]),s:val([100,100]),r:val(0),o:val(100),sk:val(0),sa:val(0)}]});
for(const [key,[name]] of Object.entries(catalog)){
 const layers=[];
 function layer(nm,shapes,{x=0,y=0,p=val([256+x,256+y,0]),s=val([100,100,100]),r=val(0),o=val(100),a=[0,0,0]}={}){
  layers.unshift({ddd:0,ind:layers.length+1,ty:shapes?4:2,nm,ks:{o,r,p,a:val(a),s},...(shapes?{shapes:shapes.reverse()}:{refId:'mark'}),ao:0,ip:0,op:180,st:0,sr:1,bm:0});
 }
 const ring=(r,c,b)=>paint(circle(r),c,b);
 const spin=seq([0,0],[84,170],[146,360],[179,360]);
 const bob=move([0,256,256],[55,256,230],[108,256,263],[158,256,256]);
 const pop=zoom([0,98],[23,107],[48,99],[75,100],[179,98]);
 const metal=[ring(203,ink,10),ring(196,honey,13),ring(192,cream,6),ring(185,sun,8),ring(177,ink,5)];
 const ticks=[];for(let j=0;j<48;j++){
  const a=j*Math.PI/24, len=j%6===0?26:j%2===0?15:8;
  ticks.push(poly(...[170,170,170-len,170-len].flatMap((r,i)=>[+(r*Math.cos(a+(i===1||i===2 ? .018:-.018))).toFixed(2),+(r*Math.sin(a+(i===1||i===2?.011:-.011))).toFixed(2)])));
 }
 const mark=(width=366,y=0,r=val(0),s=val([width/5.12,width/5.12,100]),p)=>layer('mark',null,{y,r,s,a:[256,256,0],p});
 if(key==='compass'){
  layer('Sea',[paint(circle(208),ink),...metal,paint(circle(171),sea),paint(star(147,8,.43),ink),ring(128,cyan,2)]);
  layer('Bearings',[paint(ticks,cream)],{r:seq([0,0],[71,49],[132,-4],[173,0])});
  layer('North',[paint(poly(-26,0,0,-177,26,0),rose),paint(poly(0,0,0,-177,26,0),'BD394C'),paint(poly(-26,0,0,177,26,0),white),paint(poly(0,0,0,177,26,0),cyan)],{r:seq([0,28],[52,-68],[95,49],[126,18],[153,31],[179,28])});
  layer('Cabochon',[paint(circle(93),ink),ring(90,sun,7),ring(83,cream,2)]); mark(116);
 }else if(key==='coin'){
  layer('Rim',[paint(circle(205),honey),...metal,paint(circle(168),'F6AB35'),paint(ticks,cream),ring(142,honey,5),ring(136,cream,4)],{r:spin});
  mark(190,0,seq([0,0],[35,-12],[103,10],[170,0]));
 }else if(key==='crown'){
  layer('Velvet',[paint(circle(201),'44387A'),ring(194,purple,5),paint(star(183,12,.64),'574599')],{r:spin});
  layer('Crown',[paint(poly(-146,83,-180,-102,-80,-30,0,-153,80,-30,180,-102,146,83),sun),paint(poly(-146,83,-180,-102,-92,60,92,60,180,-102,146,83),honey),paint(rect(308,34,14,0,99),cream),paint([circle(17,-180,-105),circle(17,180,-105),circle(20,0,-151)],rose),paint(circle(68),ink),ring(67,cream,6)],{s:pop});mark(91);
 }else if(key==='chest'){
  layer('Chest lid',[paint(rect(318,169,44,0,0),honey),paint(rect(301,151,38),ink),paint([rect(23,150,3,-104,0),rect(23,150,3,104,0)],sun)],{p:move([0,256,183],[36,256,216],[66,256,146],[133,256,170],[174,256,183])});
  layer('Treasure',[paint(rect(331,157,24,0,60),sun),paint(rect(307,127,16,0,61),'924C3F'),paint(rect(333,18,7,0,-9),cream),paint(circle(83,0,37),ink),paint(circle(82,0,37),sun,8)]);mark(110,37);
 }else if(key==='trophy'){
  layer('Handles',[paint([circle(65,-101,-53),circle(65,101,-53)],honey,22),paint(rect(48,126,12,0,84),sun),paint(rect(195,46,12,0,162),ink),paint(rect(170,14,6,0,140),cream)]);
  layer('Cup',[paint(circle(118,0,-51),honey),paint(rect(236,118,12,0,-99),sun),paint(rect(256,20,7,0,-155),cream),paint(circle(86,0,-52),ink),paint(circle(85,0,-52),cream,6)],{s:pop});mark(117,-52);
 }else if(key==='orb'){
  layer('Foot',[paint(poly(-67,101,67,101,112,191,-112,191),honey),paint(rect(249,25,10,0,191),sun)]);
  layer('Glass',[paint(circle(171),'453A96'),ring(162,purple,14),ring(152,cyan,3),paint(star(135,8,.68),'695BC6')],{y:-25,r:spin});
  mark(205,-25);layer('Reflection',[paint(circle(33,-78,-132,17),white),paint(circle(12,-120,-93),white)],{o:val(70)});
 }else if(key==='rocket'){
  layer('Plume',[paint(poly(-40,0,0,128,40,0),rose),paint(poly(-25,0,0,92,25,0),cream)],{y:94,s:zoom([0,100,74],[46,98,112],[80,90,65],[120,100,110],[178,100,74])});
  layer('Fins',[paint(poly(-71,-25,-144,112,0,69,144,112,71,-25),rose),paint(poly(-65,97,-88,-63,0,-209,88,-63,65,97),white),paint(poly(-43,-138,0,-209,43,-138),rose),paint(circle(68,0,-19),ink),paint(circle(63,0,-19),cyan,5),paint(rect(136,23,8,0,96),sea)]);mark(83,-19);
 }else if(key==='stamp'){
  const edges=[];for(let i=-150;i<=150;i+=30)edges.push(circle(12,i,-180),circle(12,i,180),circle(12,180,i),circle(12,-180,i));
  layer('Perforations',[paint(edges,cream),paint(rect(360,360,12),cream),paint(rect(326,326,6),sea),paint(rect(304,304,4),cyan,3)],{r:seq([0,-5],[51,5],[103,-8],[173,-5])});mark(248);
  layer('Postmark',[ring(60,rose,6),ring(47,rose,3),paint(star(32,5,.49),rose)],{x:123,y:112,r:spin,s:zoom([0,100],[38,115],[71,96],[135,100])});
 }else{
  const index=Object.keys(catalog).indexOf(key);
  const color=[cyan,rose,'8FB8FF',sun,'A2E7FA','FF743E','F16291',purple,sun,'A184FF'][index];
  if(key==='gold'||key==='sky'||key==='magic'||key==='ice'){
   layer('Halo',[ring(216,color,4),ring(207,color,2),paint(star(204,key==='ice'?6:12,.91),color,4)],{r:spin,o:val(82)});
  }
  if(key==='flame'||key==='party'||key==='sky'||key==='magic'){
   for(let i=0;i<16;i++){
    const x=50+i*27,t=i*4,r=key==='flame';
    layer('Trail '+i,[paint(r?poly(-19,37,0,-55,18,35):key==='party'?rect(9,22,3):star(10),r?i%2?rose:sun:hue[i%5])],{p:move([t,x,450],[t+50,x+11,r?245:127],[t+100,x-10,35]),r:val(r?0:i*25),o:seq([t,0],[t+23,87],[t+76,45],[t+101,0])});
   }
  }
  const scale=key==='bounce'?zoom([0,70],[18,78,56],[44,60,81],[77,76,64],[103,69,73],[151,70]):
   key==='pulse'?zoom([0,70],[28,78],[42,70],[60,76],[89,70],[128,78],[160,70]):zoom([0,70],[78,73],[159,70]);
  mark(360,0,key==='party'?seq([0,0],[28,-9],[58,9],[93,-4],[162,0]):val(0),scale,['float','bounce','magic'].includes(key)?bob:undefined);
  if(['glow','ice','gold'].includes(key))layer('Satin',[paint(poly(-42,177,18,-177,53,-177,-7,177),white),paint(poly(-67,177,-7,-177,2,-177,-58,177),white)],{p:move([13,30,256],[119,488,256]),o:seq([13,0],[48,34],[90,30],[119,0])});
 }
 for(let i=0;i<7;i++){
  const a=i*.897+.24,x=215*Math.sin(a),y=215*Math.cos(a),t=i*18;
  layer('Light '+i,[paint(star(11+i%3*5),i%2?cream:cyan)],{x,y,r:seq([t,0],[t+47,90]),s:zoom([t,13],[t+23,108],[t+47,13]),o:seq([t,0],[t+23,100],[t+47,0])});
 }
 save(key,{v:'5.9.0',fr:60,ip:0,op:180,w:512,h:512,nm:name,ddd:0,assets:[{id:'mark',w:512,h:512,u:'',p:'artwork.png',e:0}],layers});
 // Separate, versioned photograph layout. Keep the published v1 scene intact.
 const scene=JSON.parse(JSON.stringify({v:'5.9.0',fr:60,ip:0,op:180,w:512,h:512,nm:name+' · photo',ddd:0,assets:[{id:'mark',w:512,h:512,u:'',p:'artwork.png',e:0}],layers}));
 const slots={
   compass:[254,0],coin:[248,0],orb:[229,-23],stamp:[285,0],
   crown:[231,19],trophy:[219,-42],rocket:[176,-13],chest:[228,5]
 };
 const [span,offset]=slots[key]||[401,0];
 const markLayer=scene.layers.find(l=>l.refId==='mark');
 const center=[256,256+offset,0];
 const stretch=span/5.12;
 markLayer.ks.p=val(center);
 markLayer.ks.s=val([stretch,stretch,100]);
 markLayer.ks.r=val(0);
 if(!slots[key]){
   const pulse=key==='pulse'||key==='bounce';
   markLayer.ks.s=pulse?zoom([0,77],[24,81],[43,76],[69,79],[130,81],[179,77]):zoom([0,78],[81,81],[179,78]);
   if(['float','bounce','magic'].includes(key))markLayer.ks.p=move([0,256,256],[54,256,243],[122,256,263],[179,256,256]);
   if(key==='party')markLayer.ks.r=seq([0,0],[44,-3],[106,3],[175,0]);
 }else{
   // A larger, rounded enamel seat behind the photo protects its outer pixels.
   const seat={...markLayer,ind:scene.layers.length+1,nm:'Photo rim',ty:4,
     ks:{p:val(center),a:val([0,0,0]),s:val([100,100,100]),o:val(100),r:val(0)},
     shapes:[paint(rect(span+10,span+10,23),cream,4),paint(rect(span+19,span+19,26),ink)]};
   delete seat.refId;
   scene.layers.splice(scene.layers.indexOf(markLayer)+1,0,seat);
   if(key==='stamp'){
     for(const l of scene.layers)if(['Perforations','mark','Photo rim'].includes(l.nm))l.ks.r=seq([0,-3],[60,4],[123,-4],[179,-3]);
   }
 }
 for(const l of scene.layers){
   if(l.nm==='Reflection'){l.ks.p=val([228,221,0]);l.ks.o=val(39)}
   if(l.nm==='Postmark'){l.ks.p=val([410,408,0]);l.ks.s=zoom([0,5],[65,82],[83,69],[179,69])}
   if(l.nm==='Satin')l.ks.o=seq([10,0],[45,16],[95,11],[122,0]);
   if(l.nm.startsWith('Light ')){
     const t=Number(l.nm.split(' ')[1])*.897+.24;
     const distance=slots[key]?220:224/Math.max(Math.abs(Math.sin(t)),Math.abs(Math.cos(t)));
     l.ks.p=val([256+distance*Math.sin(t),256+distance*Math.cos(t),0]);
   }
 }
 writeFileSync(new URL('../assets/badge_photo_motion/'+key+'.json',import.meta.url),JSON.stringify(scene)+'\n');
}
