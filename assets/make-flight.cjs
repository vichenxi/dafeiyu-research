// Rebuild the supplemental sprite cycles from this checkout's own RGBA frames.
// Requires @napi-rs/canvas for authoring only. Each part of the walk is timed by
// the desktop gait sampler. Turns and the number of footfalls are unchanged.
const {createCanvas, loadImage} = require('@napi-rs/canvas')
const fs=require('node:fs'), path=require('node:path')
const manifest=require('./pet-manifest.json')
const base=path.join(__dirname,'pet'), tau=Math.PI*2
const cycles={}
const cached=new Map()
async function source(clip,index) {
  const file=path.join(base,manifest.clips[clip].frames[Math.round(index)])
  if(!cached.has(file)) cached.set(file,await loadImage(file))
  return cached.get(file)
}
function line(c,ink,w,draw,fill) {
  c.beginPath(); draw()
  if(fill) {c.fillStyle=fill;c.fill()}
  c.lineWidth=w;c.lineJoin=c.lineCap='round';c.strokeStyle=ink;c.stroke()
}
function star(c,x,y,r,t) {
  c.save();c.translate(x,y);c.rotate(t)
  line(c,'#99603c',2.3,()=>{
    for(let i=0;i<10;i++){const a=Math.PI*i/5-Math.PI/2,d=(i%2?.52:1)*r;c.lineTo(d*Math.cos(a),d*Math.sin(a))}
    c.closePath()
  },'#ffdb68')
  line(c,'#fff6c9',2,()=>{c.moveTo(-r*.27,-1);c.lineTo(0,-r*.46)})
  c.restore()
}
function bubble(c,x,y,r) {
  line(c,'#428dc4',1.7,()=>c.arc(x,y,r,0,tau),'#aeeaffb8')
  line(c,'white',2.4,()=>c.arc(x,y,.64*r,3.65,4.73))
}
function heart(c,x,y,r){
  c.save();c.translate(x,y);c.rotate(.22);c.scale(r,r)
  line(c,'#9d4f63',.13,()=>{c.moveTo(0,1);c.bezierCurveTo(-2,-.5,-.5,-1.5,0,-.52);c.bezierCurveTo(.5,-1.5,2,-.5,0,1);c.closePath()},'#ff9cab')
  c.restore()
}
async function cycle(name,n,frameMs,loop,paint) {
  const folder=path.join(base,name);fs.mkdirSync(folder,{recursive:true})
  const frames=[]
  for(let i=0;i<n;i++){
    const canvas=createCanvas(412,344),c=canvas.getContext('2d')
    await paint(c,i,i/n)
    const file=name+'/'+String(i).padStart(3,'0')+'.webp'
    fs.writeFileSync(path.join(base,file),canvas.toBuffer('image/webp',94))
    frames.push(file)
  }
  cycles[name]={frames,frameMs,loop}
}
async function fly(c,i,t) {
  const a=t*tau, lift=(1-Math.cos(a))*.5
  // Follow the hands and tail of a complete wing stroke, with a displaced
  // stream of air pearls. The live window adds banking from pointer velocity.
  const pose=await source('poke',68+lift*38)
  c.save();c.translate(206,172-13-10*lift);c.rotate(.065*Math.sin(a))
  c.drawImage(pose,-206,-172);c.restore()
  for(const d of [-1,1]) {
    for(let j=0;j<3;j++){
      const u=(t+j/3+(d>0?.18:0))%1
      c.save();c.globalAlpha=Math.sin(Math.PI*u)
      const x=206+d*(99+57*u),y=155+123*u-8*Math.sin(a)
      bubble(c,x,y,5+4*Math.sin(u*Math.PI))
      c.restore()
    }
    c.save(); c.translate(206,0);c.scale(d,1)
    for(let n=0;n<2;n++){
      const x=93+n*16,y=129-13*lift+n*6
      line(c,'#4682b7',6-n,()=>{c.moveTo(x,y);c.quadraticCurveTo(x+31,y+7,x+40,y+52)})
      line(c,'#edffff',3-n,()=>{c.moveTo(x,y);c.quadraticCurveTo(x+31,y+7,x+40,y+52)})
    }
    c.restore()
  }
  star(c,107,79+10*Math.sin(a),12,.22*Math.sin(a))
  star(c,314,96-10*Math.sin(a),8,-.45*Math.sin(a))
}
async function dizzy(c,i,t) {
  const u=i/71, a=u*tau, settle=Math.min(1,Math.max(0,(u-.69)/.31))
  const motion=(1-settle)*(1-.38*u)
  // Return from airborne to planted feet, then damp the sway. Keep the eyes
  // in local face coordinates so that both spirals follow the head exactly.
  c.save();c.translate(206,328-22*Math.pow(Math.max(0,1-i/6),2))
  c.rotate(.155*motion*Math.sin(2.65*a))
  if(i>4 && i<13) {const squash=.077*Math.sin((i-4)*Math.PI/8);c.scale(1+squash,1-squash)}
  c.translate(-206,-328)
  const pose=i<56?70:Math.round(118+(i-56)*4.4)
  c.drawImage(await source('startled',pose),0,0)
  if(i<56){
    for(const [x,dir] of [[187,-1],[235,1]]) {
      line(c,'#49324a',2.7,()=>c.arc(x,185,11.3,0,tau),'#fff8ea')
      line(c,'#513358',2.7,()=>{
        for(let k=0;k<=80;k++){const b=k*.14+dir*a*3.5,r=.25+.11*k;c.lineTo(x+Math.cos(b)*r,185+Math.sin(b)*r)}
      })
    }
  }
  c.restore()
  c.save();c.globalAlpha=motion
  const cy=47+7*Math.sin(2*a)
  line(c,'#dda44b',2.6,()=>c.ellipse(206,cy,90,17,-.06,0,tau))
  for(let k=0;k<3;k++){
    const b=a*2.6+k*tau/3
    star(c,206+91*Math.cos(b),cy+18*Math.sin(b)-5*Math.cos(b),13+3*Math.sin(b),b)
  }
  c.restore()
}
const styles={
  exuberant:[39,.052,8],dependent:[55,.018,3],relaxed:[58,-.035,2],
  docile:[62,-.018,1],hostile:[42,-.108,0],anxious:[47,-.075,3],
  disdainful:[61,.067,0],bored:[69,-.072,0],sleepy:[76,-.095,0]
}
async function walk(style,c,i,t) {
  const [,angle,bounce]=styles[style],a=t*tau
  const hop=(1-Math.cos(2*a))*.5
  // The feet remain on the source contact plane. Accelerate the leg and
  // window together in Swift instead of skipping, duplicating or easing frames.
  c.save();c.translate(184,326-bounce*hop)
  c.rotate(angle+(style==='anxious'?.034:.013)*Math.sin(a))
  if(style==='hostile') c.scale(1+.022*(1-hop),1-.035*(1-hop))
  c.drawImage(await source('crab_walk',149+i),-184,-326)
  // Anchor little eyelid/brow shapes in the moving face, before the body leans.
  c.translate(-184,-326)
  const eye=[157,156,156,155,155,155,155,155,155,155,156,155,156,155,156][i]
  const lid=[190,190,190,192,193,193,192,192,191,191,192,193,194,194,192][i]
  if(style==='sleepy'||style==='exuberant'||style==='relaxed'){
    c.save();c.translate(eye,lid)
    const skin=c.createLinearGradient(0,-1,0,21)
    skin.addColorStop(0,'#f8d9c5');skin.addColorStop(1,'#ffe5ce')
    c.fillStyle=skin
    c.beginPath();c.moveTo(-12,5);c.quadraticCurveTo(0,-7,13,3)
    c.lineTo(13,14);c.quadraticCurveTo(-2,24,-9,18);c.closePath();c.fill()
    const smiling=style==='exuberant',h=smiling?11:8
    line(c,'#361e28',3.9,()=>{c.moveTo(-10,h);c.quadraticCurveTo(1,smiling?-1:17,11,h-1)})
    c.restore()
  } else if(style==='hostile'||style==='disdainful'||style==='anxious'){
    line(c,'#381f29',3.3,()=>{c.moveTo(eye-11,lid+3);c.lineTo(eye+10,lid+(style==='hostile'?-6:style==='anxious'?7:3))})
  }
  c.restore()
  const x=301,y=113+6*Math.sin(a)
  switch(style){
    case 'sleepy':
      c.font='bold 34px Helvetica';c.lineWidth=5;c.strokeStyle='#fff';c.fillStyle='#425998'
      c.strokeText('z',x,y);c.fillText('z',x,y);c.strokeText('Z',x+17,y-22);c.fillText('Z',x+17,y-22);break
    case 'exuberant': star(c,x,y,15,.3*Math.sin(a));star(c,x+23,y-26,9,.3*Math.cos(a));break
    case 'dependent':heart(c,x,y,14+2*Math.cos(a));break
    case 'relaxed':
      for(const [color,w] of [['#fff',10],['#5a83b3',6]]){
        line(c,color,w,()=>{c.moveTo(x-5,y+1);c.lineTo(x-5,y-25);c.lineTo(x+14,y-31);c.lineTo(x+14,y-5)})
        for(let n=0;n<2;n++){line(c,color,w*.65,()=>c.ellipse(x-10+n*19,y+1-n*6,6,4,-.4,0,tau),color)}
      }break
    case 'hostile':
      c.save();c.translate(x,y);c.rotate(.14*Math.sin(a))
      for(let k=0;k<4;k++){
        for(const [ink,w] of [['#fff',10],['#cf5360',6]])line(c,ink,w,()=>{c.moveTo(-16,-5);c.quadraticCurveTo(-4,-4,-5,-16)})
        c.rotate(Math.PI*.5)
      }c.restore();break
    case 'anxious':
      line(c,'#4d83ae',2.5,()=>{c.moveTo(x,y-20);c.bezierCurveTo(x+40,y+35,x-40,y+35,x,y-20)},'#ade9ff')
      line(c,'white',3,()=>{c.moveTo(x-6,y+2);c.lineTo(x-4,y-3)});break
    case 'bored':
      c.save();c.translate(78,244+Math.sin(a)*3)
      line(c,'#919bc0',2,()=>{c.moveTo(20,3);c.bezierCurveTo(0,5,0,-21,-14,-12);c.bezierCurveTo(-32,-10,-19,5,-14,7);c.bezierCurveTo(-14,20,-2,15,1,8);c.closePath()},'#fffef1');c.restore();break
    case 'disdainful':
      for(let n=0;n<3;n++)line(c,'white',2,()=>c.arc(x+n*12,y+2*Math.sin(a+n),4.5,0,tau),'#4f4e75')
      break
    case 'docile':bubble(c,x,y,9);bubble(c,x+16,y-16,5);break
  }
}
;(async()=>{
  await cycle('circle_flight',32,40,true,fly)
  await cycle('dizzy',72,42,false,dizzy)
  for(const [key,[ms]] of Object.entries(styles))await cycle('walk_'+key,15,ms,true,(...args)=>walk(key,...args))
  fs.writeFileSync(path.join(__dirname,'flight.json'),JSON.stringify(cycles,null,2)+'\n')
})().catch(e=>{console.error(e);process.exitCode=1})
