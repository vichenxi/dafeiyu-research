// Authoring recipe for the desktop companion's reading, play, and writing cycles.
// Run with node and @napi-rs/canvas. Only original local character frames are
// sampled. No system fonts, remote requests or game assets are required.
const fs = require('node:fs')
const path = require('node:path')
const {createCanvas,loadImage,Path2D} = require('@napi-rs/canvas')
const base = path.join(__dirname,'pet')
const tail = require('./pet-manifest.json').clips.dependency.frames
const count=136, tau=Math.PI*2
const ink='#392f46',cream='#fff5df',skin='#ffdfcb'
const mix=(x,y,u)=>x+(y-x)*u
function ease(t,a,b) {
  const u=Math.max(0,Math.min(1,(t-a)/(b-a)))
  return u*u*(3-2*u)
}
const peak=(t,c,w)=>1-ease(Math.abs(t-c),0,w)
const inRange=(t,start,end,d)=>ease(t,start,start+d)*(1-ease(t,end-d,end))
function local(c,x,y,angle,fn){
  c.save();c.translate(x,y);c.rotate(angle);fn();c.restore()
}
function render(c,p,f,s,w=1.6){
  if(f){ c.fillStyle=f;c.fill(p) }
  if(s){ c.strokeStyle=s;c.lineWidth=w;c.stroke(p) }
}
const shape=(c,d,f,s,w)=>render(c,new Path2D(d),f,s,w)
const line=(c,d,s,w)=>shape(c,d,null,s,w)
function round(c,x,y,w,h,r,f,s,b){
  const p=new Path2D();p.roundRect(x,y,w,h,r);render(c,p,f,s,b)
}
function oval(c,x,y,rx,ry,f,s,b){
  const p=new Path2D();p.ellipse(x,y,rx,ry,0,0,tau);render(c,p,f,s,b)
}
function shade(c,y,Y,...colors){
  const g=c.createLinearGradient(0,y,0,Y)
  colors.forEach((k,i)=>g.addColorStop(i/(colors.length-1),k))
  return g
}
function twinkle(c,x,y,r,phase){
  if(r<.1)return
  local(c,x,y,phase,()=>{
    c.scale(r,r)
    shape(c,'M0 -1 Q.07 -.15 .78 0 Q.07 .15 0 1 Q-.07 .15 -.78 0 Q-.07 -.15 0 -1Z','#ffe58c','#ac764b',.14)
    oval(c,0,0,.14,.22,'#fff')
  })
}
// Each eye follows a separate scan path tied to the current line, platform
// or notebook stroke. The bottom edge of the source fringe stays in place.
function gaze(c,x,y,look,down,lids,mirror){
  local(c,x,y,0,()=>{
    c.scale(mirror,1)
    if(lids>.72){
      // The closed upper lid takes over from the original lash rim.
      shape(c,'M-15 1 Q-15 -8 -10 -13 Q-4 -19 4 -16 L7 -9 L12 -3 L11 12 Q-3 15 -12 11Z',
        shade(c,-17,15,'#f4d9cb','#ffebd5','#f5d7c9'))
      line(c,'M-11 5 Q-3 -3 8 4','#3f2833',3.2)
      line(c,'M-13 3 L-10 4','#3f2833',2)
      return
    }
    const eye=new Path2D('M-15 0 Q-14 -9 -7 -10 Q-2 -14 6 -11 L12 -3 L11 12 Q-4 13 -11 11 Z')
    render(c,eye,'#ffe5d4')
    c.save();c.clip(eye)
    const top=mix(-10,3,lids)
    const opening=new Path2D('M-14 '+(top+7)+' Q-5 '+(top-7)+' 10 '+(top+3)+' L12 10 Q-2 14 -14 10 Z')
    c.clip(opening)
    render(c,opening,shade(c,-12,12,'#c1b7bf','#fff4ec','#ffeadb'))
    const u=look*mirror, v=down
    oval(c,u,v,8.7,11.5,shade(c,-10,12,'#191c46','#2e4174','#548bb4','#cde3d9'),'#363452',.9)
    oval(c,u,v-1,4.1,6.4,'#242856')
    oval(c,u-2*mirror,v-6,2.6,2.6,'#fff')
    oval(c,u+4*mirror,v+3,1.25,1.25,'#e1fcff')
    c.restore()
    line(c,'M-15 '+(top+7)+' Q-5 '+(top-7+12*lids)+' 9 '+(top+3),'#342337',2.8)
  })
}
function face(c,time,look,smile,blink,glasses){
  const eye=1.6+Math.sin(time*tau*.46)*.52
  gaze(c,180.5,189,look,eye,blink,1)
  gaze(c,226.5,189,look,eye,blink,-1)
  const mask=c.createRadialGradient(203,208,10,203,208,15)
  mask.addColorStop(0,'#f5dfce');mask.addColorStop(1,'#f5dfce00')
  oval(c,203,208,16,15,mask)
  if(smile>.1) {
    const w=4+5*smile, h=1+8*smile
    local(c,203,206,0,()=>{
      shape(c,'M-'+w+' 0 Q0 2 '+w+' 0 Q0 '+(h*1.8)+' -'+w+' 0Z','#df8b88','#9b635f',1.05)
      if(h>4)oval(c,0,h*.61,w*.43,h*.2,'#f2b2a1')
    })
  } else line(c,'M199 207 Q203 210 207 207','#965c57',1.4)
  if(!glasses)return
  local(c,203.5,194+Math.sin(time*2.17),0,()=>{
    line(c,'M-5 -1 Q0 -6 5 -1 M-41 -3 L-46 -6 M41 -3 L46 -7',ink,2.8)
    for(const d of [-1,1]){
      oval(c,23*d,0,17.8,15.4,'#8dd4f729','#4d3340',2.8)
      oval(c,23*d,0,17.7,15.4,null,'#eab770',1.08)
      local(c,23*d,0,0,()=>{
        line(c,'M-12 -5 Q-11 -9 -6 -10','#ffffffe3',1.6)
        line(c,'M-11 10 Q-6 14 -1 13','#fff4bf',1.4)
      })
    }
  })
}
function sleeve(c,x,y,side){
  const arm='M'+side*31+' -17 Q'+side*48+' 16 '+x+' '+y
  line(c,arm,ink,19);line(c,arm,shade(c,-12,11,'#38395b','#22233f'),15.5)
  local(c,x,y,side*-.42,()=>{
    shape(c,'M-9 -4 Q-6 -10 0 -7 Q6 -10 9 -3 L9 5 Q4 9 0 7 Q-5 10 -9 4Z',cream,'#726078',1.3)
    line(c,'M-4 -4 L-3 3 M3 -5 L3 3','#c6aeb3',1)
  })
}
function grasp(c,x,y,side,tilt=0){
  local(c,x,y,tilt,()=>{
    c.scale(-side,1)
    shape(c,'M-5 -5 Q-3 -10 0 -10 Q3 -10 2 -6 Q4 -7 7 -8 Q11 -8 11 -5 Q14 -4 12 0 Q14 2 11 5 Q10 8 4 9 Q-3 11 -7 5 Q-10 -1 -5 -5Z',shade(c,-10,8,'#fff1d7',skin,'#ecc4b3'),ink,1.6)
    line(c,'M11 -5 L6 -4 M12 0 L7 1 M11 5 L7 6','#bb8279',1)
    line(c,'M-3 -5 Q-2 -8 0 -8','#fff7eb',1.4)
  })
}
function reading(c,t){
  const page=(t+.02)%3.4
  const u=ease(page,2.05,2.88)
  const pulse=Math.sin(u*Math.PI)
  const scan=page/2.1*5
  const look=page<2.1?mix(-2.65,2.65,scan%1):mix(2.65,-2.65,u)
  const blink=peak(page,2.85,.135)
  face(c,t,look,.05+.46*peak(page,1.9,.35),blink,true)
  local(c,209+Math.sin(t*1.9)*2,251+2*Math.sin(t*2)-pulse*1.5,-.02+.026*Math.sin(t*2),()=>{
    sleeve(c,-53,6,-1);sleeve(c,53,6,1)
    // A real spine with two page blocks. The turning leaf crosses the gutter
    // in perspective and its free edge follows a half-turn above the cover.
    for(const d of [-1,1])local(c,0,0,0,()=>{
      c.scale(d,1)
      shape(c,'M0 -18 Q16 -32 52 -32 L52 14 Q15 18 0 28Z',shade(c,-32,-17,'#fffced','#e7ce9f'),ink,1.8)
      line(c,'M4 -19 Q18 -27 49 -29 M8 -17 Q29 -25 49 -26','#b38462',.8)
    })
    if(pulse>.005){
      const edge=49*Math.cos(u*Math.PI),yy=-29-16*pulse
      const bend=edge*.46-18*pulse
      shape(c,'M0 -18 Q'+bend+' '+(yy-8*pulse)+' '+edge+' '+yy+' L'+(edge+6*pulse)+' '+(yy+33)+' Q'+bend+' -1 0 14 Z',shade(c,yy,yy+33,'#fffdf2','#f2dcb1'),'#765768',1.2)
      for(let j=0;j<3;j++)line(c,'M2 '+(-16+j*4)+' Q'+bend+' '+(yy+2+j*4)+' '+edge*.85+' '+(yy+6+j*4),'#a88f7f',.8)
    }
    shape(c,'M-15 13 L-13 42 L-8 37 L-4 41 L-6 17Z','#dc7461','#623d4e',1.45)
    for(const d of [-1,1])local(c,0,0,0,()=>{
      c.scale(d,1)
      shape(c,'M0 -16 Q24 -27 54 -25 Q57 -25 57 -21 L57 20 Q57 23 54 23 Q26 21 0 33Z',shade(c,-25,30,'#45828b','#246271','#194067'),ink,2.5)
      line(c,'M5 -14 Q24 -22 53 -21 L53 19 Q24 18 5 27 Z','#efc983',1.1)
      line(c,'M51 -11 L51 -19 L42 -19 M51 10 L51 17 L42 17','#f4d397',1.4)
    })
    shape(c,'M-3 -16 Q0 -17 3 -16 L3 32 Q0 33 -3 32Z','#1a3356','#403146',1.25)
    line(c,'M-3 -11 L3 -11 M-3 24 L3 24','#e9bc77',1.25)
    shape(c,'M-20 -12 C-44 -19 -46 19 -19 14 Q-12 12 -10 5 Q-31 14 -20 -12Z','#ffc875','#874959',1)
    twinkle(c,-16,-4,6,.18);twinkle(c,19,-6,5,.38)
    line(c,'M14 8 Q20 4 26 7 T42 6 M14 12 Q24 9 30 11 T41 10','#b8dde1',1)
    twinkle(c,33,-11,3,.2)
    grasp(c,-54,6,-1,-.4)
    grasp(c,54-6*pulse,6-17*pulse,1,.34-.6*pulse)
  })
  twinkle(c,301,120,10*peak(t,4.4,.5),.26)
  twinkle(c,316,136,6*peak(t,4.58,.44),.4)
}
// A tiny side-scroller unique to her handheld, with synchronized button,
// jumping, scoring, and finish poses. No input is needed from the user.
function goldStar(c,x,y,r,turn) {
  if(r<.15)return
  local(c,x,y,turn,()=>{
    const p=new Path2D()
    for(let i=0;i<10;i++) {
      const angle=Math.PI*i/5-Math.PI/2,dist=(i%2?.53:1)*r
      p.lineTo(Math.cos(angle)*dist,Math.sin(angle)*dist)
    }
    p.closePath()
    render(c,p,shade(c,-r,r,'#fff6a0','#ffcf36','#ff9b36'),'#a25539',Math.max(1,r*.125))
    line(c,'M'+(-.24*r)+' 0 L0 '+(-r*.32),'#fffbd4',Math.max(.8,r*.16))
  })
}
function pocketScreen(c,t,jump,finish){
  const stage=new Path2D();stage.roundRect(-38,-19,76,38,4)
  render(c,stage,shade(c,-20,18,'#6268aa','#a2daeb','#c6efdd'))
  c.save();c.clip(stage)
  function pixel(x,y,w,h,color){ c.fillStyle=color;c.fillRect(x,y,w,h) }
  for(let i=0;i<3;i++) {
    const x=(i*40+120-t*12)%120-55
    pixel(x,-12,15,3,'#f5faffbf');pixel(x+4,-15,7,4,'#f5faffbf')
    const hill=(i*41+246-t*17)%123-55
    oval(c,hill,14,20,12+i%2*6,'#5aa6a5')
  }
  pixel(-39,11,78,10,'#305776');pixel(-39,11,78,3,'#8cd584')
  for(let i=0;i<8;i++)pixel((i*12+288-t*35)%96-48,15,4,2,'#7b8faa')
  if(!finish) {
    const x=38-(t%1.36)*66
    pixel(x,4,8,7,'#773d59');pixel(x+1,5,6,5,'#e86261');pixel(x+2,5,3,2,'#ffa688')
    // A jump collects a star just before the bunny clears the block.
    const caught=ease(t%1.36,.72,.85)
    goldStar(c,x+1,-8,8.2*(1-caught),-.12)
    if(caught>0) {
      const glint=peak(t%1.36,.87,.17)
      twinkle(c,-28,-12,6*glint,0)
      twinkle(c,-9,-4,5*glint,.2)
    }
  }
  // Tiny white bunny. Each foot alternates before both tuck up for a jump.
  local(c,-18+32*ease(t,5.44,6.1),4-jump*15,.13*jump,()=>{
    const leg=Math.sin(t*24)*1.5*(1-jump)
    round(c,-4,2,3,4+leg,1,cream,ink,1.1);round(c,1,2,3,4-leg,1,cream,ink,1.1)
    shape(c,'M-4 3 L-5 -3 L-6 -9 L-3 -9 L-2 -5 L0 -5 L1 -10 L4 -10 L4 -4 L6 -3 L6 2 L4 4 L-3 4 Z',cream,ink,1.3)
    pixel(2,-2,2,2,ink);pixel(-1,0,2,1.5,'#ec8685')
  })
  if(finish) {
    for(let i=0;i<3;i++)goldStar(c,-28+i*11,-2+Math.sin(t*11+i)*2,6,.1)
  }
  c.restore()
}
function gaming(c,t){
  const time=t%1.36
  const finish=t>=5.44
  const press=peak(time,.47,.17)
  const win=inRange(t,5.44,6.75,.23)
  const jump=finish?peak(t,6.08,.42):Math.sin(Math.PI*ease(time,.37,1.30))
  const tilt=.04*Math.sin(t*tau/1.36)+jump*.045
  face(c,t,Math.sin(t*4)*1.5,.75*jump+win*.25,Math.max(peak(t,2.78,.12),win),false)
  local(c,209+3*Math.sin(t*tau/1.36),248-7*jump-4*win,tilt,()=>{
    sleeve(c,-58,9,-1);sleeve(c,58,9,1)
    round(c,-66,-23,132,53,15,shade(c,-19,27,'#fcad64','#dd704c','#a5454f'),ink,2.8)
    round(c,-65,-25,130,49,14,shade(c,-24,23,'#ffd994','#ffb966','#f78a50'),ink,2.15)
    round(c,-42,-23,84,47,6,'#373853','#4b3450',2.1)
    pocketScreen(c,t,jump,finish)
    const d=-53
    local(c,d,-6,0,()=>{
      shape(c,'M-3 -8 L3 -8 L3 -3 L8 -3 L8 3 L3 3 L3 8 L-3 8 L-3 3 L-8 3 L-8 -3 L-3 -3Z','#475479',ink,1.4)
      line(c,'M-2 -6 L2 -6 M-6 -1 L-2 -1','#adc6cf',1.3)
    })
    for(const [x,y,f] of [[55,-8,'#e6656a'],[48,1,'#57b9bc']]) {
      oval(c,x,y,5.3,5.3,'#803e53',ink,1.2)
      oval(c,x,y-1.3+press,4.7,4.7,f,ink,.9)
      oval(c,x-1,y-2.5+press,1.5,1.1,'#ffedcb')
    }
    for(let side of [-1,1]){
      line(c,'M'+side*47+' -20 L'+side*55+' -20','#fff9d1',1.5)
      grasp(c,side*62,10,side,.2*side)
      local(c,side*62,8,side*.18,()=>{
        c.scale(-side,1)
        const k=side===1?press:.5+.45*Math.sin(t*18)
        local(c,1,-4,-1.36+.65*k,()=>{
          shape(c,'M-3 -3 Q5 -5 10 -4 Q15 -2 13 2 Q11 5 0 4',skin,'#654553',1.2)
          line(c,'M6 -2 L10 -1','#fff7e6',1.4)
        })
      })
    }
  })
  if(!finish) {
    const caught=ease(time,.71,1.32)
    const k=Math.floor(t/1.36)
    goldStar(c,307+17*caught,168-72*caught,17*Math.sin(Math.PI*caught),.56-1.15*caught)
    twinkle(c,337,130-16*caught,7*peak(caught,.66,.33),.25*k)
  }
  for(const [x,y,n,a] of [[98,137,15,-.25],[83,160,8,.22],[302,92,13,.26],[325,112,8,.12]]) {
    twinkle(c,x,y+4*Math.cos(t*8),n*win,a+Math.sin(6*t)*.16)
  }
}
function journal(c,t){
  const draw=ease(t,.24,5.56)*4
  const index=Math.min(3,Math.floor(draw))
  const k=draw-index
  const e=ease(k,.04,.82),next=ease(k,.82,1)
  const last=index===3
  const done=ease(t,5.32,5.9)
  const x=mix(6,36,e)-(last?0:30*next)-3*done
  const y=-18+9*(index+next)+1.4*Math.sin(k*tau*6)-7*Math.sin(Math.PI*next)-10*done
  face(c,t,Math.min(2.25,(x-10)/11),.68*done,Math.max(peak(t,1.6,.1),peak(t,4.72,.12)),false)
  local(c,205,255+1.5*Math.cos(t*2.8),-.07,()=>{
    sleeve(c,-48,9,-1);sleeve(c,47,10,1)
    // Two cream leaves taper into the curved gutter. The ink appears only
    // under the pen, one stroke at a time, then the pen lifts for each return.
    shape(c,'M-49 -18 Q-27 -25 -2 -18 Q19 -29 49 -25 L58 28 Q16 23 0 34 Q-24 27 -56 32 Z',
      shade(c,-24,32,'#ffb894','#d46c75','#9d495b'),ink,2.4)
    shape(c,'M-23 18 L-23 40 L-18 35 L-14 39 L-15 18Z','#ef946d','#753547',1.35)
    shape(c,'M-46 -20 Q-26 -26 -2 -21 Q19 -31 46 -26 L54 22 Q18 18 0 29 Q-23 24 -52 27 Z','#ebb984','#804857',1.45)
    shape(c,'M-46 -23 Q-26 -28 -2 -22 Q19 -33 46 -29 L53 18 Q18 14 0 25 Q-23 20 -51 24 Z',
      shade(c,-29,23,'#fff1d7','#fffbdc','#f6d8b7'),'#895968',1.4)
    line(c,'M-2 -22 L0 25','#ca9675',1.65)
    for(let j=0;j<4;j++) {
      const v=j*9-12
      line(c,'M-42 '+v+' L-6 '+v,'#d0bcb0',1)
      line(c,'M6 '+v+' Q26 '+(v-8)+' 43 '+(v-6),'#d0bcb0',1)
      const inkWidth=j<index?31:j===index?e*31:0
      if(inkWidth>0){
        let d='M6 '+(v-5)
        for(let w=1;w<=inkWidth;w++)d+=' L'+(6+w)+' '+(v-6+Math.cos(w*1.63+j)*1.3+Math.cos(w*.49))
        line(c,d,'#735371',1.5)
      }
    }
    local(c,-25,-1,.1,()=>{
      shape(c,'M0 9 C-22 -3 -6 -14 0 -6 C6 -15 20 -6 0 9Z','#ed8485','#aa5869',1.5)
      line(c,'M-7 -4 Q-6 -6 -4 -6','#fff6cf',1.7)
    })
    grasp(c,-51,9,-1,-.2)
    const a=.66+.09*Math.sin(k*11)+.51*done
    const hx=x+23*Math.sin(a),hy=y-23*Math.cos(a)
    const arm='M49 3 Q'+(hx+13)+' 14 '+hx+' '+hy
    line(c,arm,ink,17);line(c,arm,shade(c,-21,9,'#484859','#2d2b48','#383957'),13)
    line(c,'M'+(hx+7)+' '+(hy+7)+' l-5 4','#66627b',1.2)
    oval(c,hx+5,hy+3,8,9,cream,'#564362',1.4)
    local(c,x,y,a,()=>{
      shape(c,'M0 0 L-4 -12 L4 -12Z','#fbcd8a',ink,1.3)
      line(c,'M0 0 L0 -5',ink,2.2)
      round(c,-4,-47,8,36,3,shade(c,-47,-11,'#78c8d5','#4893b8','#345085'),ink,1.7)
      round(c,-4,-46,8,7,2,'#f1bd6e','#854457',1.1)
      line(c,'M-1 -38 L-1 -30','#d0f4fd',1.1)
    })
    grasp(c,hx,hy,1,-.3)
  })
  twinkle(c,305,140,10*peak(t,6.0,.61),.28)
  twinkle(c,323,154,6*peak(t,6.16,.5),.44)
}
async function build(){
  const all={}, source=await Promise.all(tail.map(name=>loadImage(path.join(base,name))))
  for(const [name,draw] of Object.entries({reading,gaming,journaling:journal})){
    fs.mkdirSync(path.join(base,name),{recursive:true})
    const frames=[]
    for(let i=0;i<count;i++){
      const canvas=createCanvas(412,344),c=canvas.getContext('2d')
      c.lineCap=c.lineJoin='round'
      c.drawImage(source[i%source.length],0,0)
      c.clearRect(0,343,412,1) // Ignore stray alpha from the source tail dust.
      draw(c,i/20)
      const filename=name+'/'+String(i).padStart(3,'0')+'.webp'
      fs.writeFileSync(path.join(base,filename),canvas.toBuffer('image/webp',94))
      frames.push(filename)
    }
    all[name]={frames,frameMs:50,loop:false}
  }
  fs.writeFileSync(path.join(__dirname,'hobbies.json'),JSON.stringify(all,null,2)+'\n')
}
build().catch(e=>{console.error(e);process.exitCode=1})
