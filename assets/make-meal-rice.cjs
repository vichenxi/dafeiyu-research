// Offline art recipe. Pass a full upstream assets/pet directory; the app uses baked WebP frames.
const fs = require("node:fs/promises");
const path = require("node:path");
const { createCanvas, loadImage, Path2D } = require("@napi-rs/canvas");
const upstream = process.argv[2];
if (!upstream) throw Error("Expected the source assets/pet directory");
const width = 412, height = 344, length = 145;
const make = () => createCanvas(width,height);
const tau = 2 * Math.PI;
const clipName = "meal_rice";
const cache = new Map();
async function frame(name,n) {
    const key = name + "_" + String(n).padStart(3,"0") + ".webp";
    if (!cache.has(key)) cache.set(key, await loadImage(path.join(upstream,name,key)));
    return cache.get(key);
}
function phase(t,a,b) { const k=Math.max(0, Math.min(1,(t-a)/(b-a))); return k*k*(3-2*k); }
function mix(a,b,r) { return a+(b-a)*r; }
function shape(c, d, fill, stroke, w=1.8) {
    const p = new Path2D(d);
    c.fillStyle=fill;c.fill(p);
    if (stroke) {c.lineJoin="round";c.lineWidth=w;c.strokeStyle=stroke;c.stroke(p);}
}
function oval(c,x,y,rx,ry,fill,stroke,w=1.5) {
    c.beginPath();c.ellipse(x,y,rx,ry,0,0,tau);c.fillStyle=fill;c.fill();
    if(stroke){c.strokeStyle=stroke;c.lineWidth=w;c.stroke();}
}
function gradient(c,y1,y2,stops) {
    const g=c.createLinearGradient(0,y1,0,y2);
    for(const [n,k] of stops)g.addColorStop(n,k);
    return g;
}
const ink="#514451", aqua="#abc9cd";
function rice(c,x,y,scale=1) {
    c.save();c.translate(x,y);c.scale(scale,scale);
    shape(c,"M-27 2 Q-27 -3 -22 -4 Q-21 -8 -16 -7 Q-12 -13 -7 -10 Q-3 -16 2 -12 Q7 -14 10 -10 Q15 -13 18 -8 Q23 -8 24 -4 Q29 -3 28 1 Q12 9 -11 7 Q-24 7 -27 2 Z",
          gradient(c,-14,7,[[0,"#ffffef"],[.48,"#fff5d3"],[1,"#d6c7aa"]]),"#aa9d8a",.95);
    c.lineWidth=1.15;c.lineCap="round";
    for(const [gx,gy] of [[-20,0],[-14,-4],[-8,3],[-5,-7],[2,0],[8,-5],[17,-3],[20,1]]){
        c.strokeStyle="#d2bca4";c.beginPath();c.moveTo(gx,gy);c.quadraticCurveTo(gx+2,gy+2,gx+4,gy-.6);c.stroke();
    }
    c.restore();
}
function pot(c,x,y,opening,handle,steamTime) {
    c.save();c.translate(x,y);
    // Sloped shoulders, lock, display, feet and steam valve belong to the appliance.
    oval(c,-26,43,7.5,3.2,ink);oval(c,25,43,7.5,3.2,ink);
    shape(c,"M-43 -1 C-43 -13 -33 -15 0 -15 C32 -15 43 -12 43 0 L40 31 Q39 45 0 45 Q-37 44 -40 34 Z",
      gradient(c,-14,45,[[0,"#e6f6f3"],[.32,"#c3dedd"],[.77,"#abd0cf"],[1,"#80a9b1"]]),ink);
    shape(c,"M-38 16 Q-35 37 -26 38 Q3 48 33 35 Q25 44 -2 45 Q-32 43 -36 37 Z","#91b9bf");
    oval(c,0,-4,42.9,12.8,"#c3dcda",ink,1.8);
    oval(c,0,-4,35.9,9.4,"#54565c","#8b9eaa",1.9);
    if(opening>0.008)rice(c,-1,-4,.99);
    shape(c,"M-17 14 Q-17 11 -13 11 L11 11 Q16 11 16 15 L15 27 Q14 30 11 30 L-13 30 Q-17 30 -17 26 Z","#f0e5cd","#78878e",1.2);
    shape(c,"M-11 14 H6 Q8 14 8 16 V20 H-11Z","#63767b");
    c.fillStyle="#f1e8b3";c.fillRect(-8,16,4,1.7);c.fillRect(-1,16,4,1.7);
    oval(c,-7,25.6,2.3,1.6,"#efa08d");oval(c,2,25.6,2.3,1.6,"#a0bfc0");
    // A fixed rear hinge. The center of the lid rises while its rear lip stays attached.
    const tilt=opening*1.66;
    const ry=Math.max(3,12*Math.cos(tilt)+23*Math.sin(tilt));
    const cy=-15+11*Math.cos(tilt)-22*Math.sin(tilt);
    oval(c,0,cy-1,44,ry+2,gradient(c,cy-ry,cy+ry,[[0,"#e6eee5"],[.8,"#ccd9cc"],[1,"#a2b7b0"]]),ink,2);
    if(opening>0.13){
        c.save();c.globalAlpha=phase(opening,.13,.55);
        oval(c,0,cy-1,37,Math.max(2,ry-3),"#a0a9a9","#6d7379",1.4);
        oval(c,0,cy-1,31,Math.max(1,ry-6),"#bdc2be","#959b97",1);
        oval(c,0,cy-1,7,Math.max(1,(ry-3)*.26),"#dce1d9","#929797",1);
        for(const dx of [-21,22])for(const dy of [-5,2])oval(c,dx,cy+dy,1,.9,"#7c8588");
        c.restore();
    } else {
        oval(c,19,cy-3,5,2.4,"#8e9f9e","#6b757c",1);
    }
    if(handle>.015) {
        c.save(); c.globalAlpha=Math.min(1,handle*2);
        const lift=13*handle;
        const arc=new Path2D("M-30 -7 Q-32 "+(-14-lift)+" -19 "+(-15-lift)+" L18 "+(-15-lift)+" Q31 "+(-15-lift)+" 31 -7");
        c.lineCap="round";c.lineWidth=6.7;c.strokeStyle="#626975";c.stroke(arc);
        c.lineWidth=3.6;c.strokeStyle="#afc7c5";c.stroke(arc);c.restore();
    }
    if(opening>.7){
        for(let j=0;j<3;j++){
            const p=(steamTime*.95+j*.31)%1;
            if(p<0)continue;
            c.save();c.globalAlpha=.63*Math.sin(Math.PI*p)*phase(opening,.7,1);
            c.lineWidth=2.7;c.lineCap="round";c.strokeStyle="#f9f6e5";
            const xx=-20+19*j+2*Math.sin(p*tau), yy=-12-21*p;
            c.beginPath();c.moveTo(xx,yy);c.bezierCurveTo(xx-5,yy-6,xx+6,yy-9,xx+1,yy-16);c.stroke();c.restore();
        }
    }
    c.restore();
}
// Feathered patches transfer original eye and mouth performances onto a single body pose.
function face(c,image,x,y,rx,ry,opacity,dx=0,dy=0) {
    if(opacity<=.001)return;
    const layer=make(),m=layer.getContext("2d");m.drawImage(image,dx,dy);
    m.globalCompositeOperation="destination-in";m.save();m.translate(x,y);m.scale(rx,ry);
    const g=m.createRadialGradient(0,0,.75,0,0,1);g.addColorStop(0,"white");g.addColorStop(1,"transparent");
    m.fillStyle=g;m.fillRect(-1,-1,2,2);m.restore();c.save();c.globalAlpha=opacity;c.drawImage(layer,0,0);c.restore();
}
function sleeve(c,sx,sy,hx,hy,hand=true) {
    // Flow the sleeve over a bent elbow, tapering into a pale shirt cuff.
    const elbowX=sx+(hx-sx)*.47 + (hx<sx ? -6 : 5);
    const elbowY=Math.max(sy+10, (sy+hy)/2+5);
    const line=new Path2D(`M${sx} ${sy} Q${elbowX} ${elbowY} ${hx} ${hy}`);
    c.save();c.lineCap="round";c.strokeStyle="#413746";c.lineWidth=15.1;c.stroke(line);
    c.strokeStyle="#292637";c.lineWidth=12.5;c.stroke(line);
    const angle=Math.atan2(hy-elbowY,hx-elbowX);c.translate(hx,hy);c.rotate(angle);
    shape(c,"M-8 -6.7 Q-5 -7.5 -3 -6 L-1 -5 L-2 -2 Q0 0 -2 2 L-1 5 Q-5 7 -8 6Z","#f7eadc","#927f79",.9);
    if(hand){
        oval(c,.5,.2,5.9,4.2,"#ffe0c7","#826b64",1.05);
        oval(c,-.7,-2.4,2.8,2,"#ffe4d0",null);
    }
    c.restore();
}
function spoon(c,hx,hy,tx,ty,amount,opacity) {
    c.save();c.globalAlpha=opacity;
    const a=Math.atan2(ty-hy,tx-hx),dist=Math.hypot(tx-hx,ty-hy);
    c.translate(hx,hy);c.rotate(a);
    shape(c,`M-7 -1.3 L${dist-4} -1.7 L${dist-3} 1.7 L-7 2 Q-10 0 -7 -1.3Z`,"#d8dcd7","#777b80",1.1);
    c.translate(dist,0);c.rotate(-a-.08);
    oval(c,0,1,12.7,4.9,"#cbd4d5","#737f89",1.35);
    if(amount>.02){c.save();c.scale(1,amount);rice(c,0,0,.48);c.restore();}
    c.restore(); oval(c,hx,hy,4.9,3.8,"#ffe3d0","#8e716d",1.1);
}
async function draw(i) {
    const c=make(),ctx=c.getContext("2d"),t=i/(length-1);
    const pull=phase(t,.035,.19), front=phase(t,.19,.37), opening=phase(t,.41,.53);
    const cx=mix(mix(203,115,pull),159,front), cy=mix(253,250,pull)-10*Math.sin(front*Math.PI)+front*15;
    // Bring the whole pot around her outline before it crosses in front of the apron.
    const behind=t<.19;
    if(behind && t>.02){ ctx.save();ctx.globalAlpha=phase(t,.02,.075);pot(ctx,cx,cy,opening,1,0);ctx.restore(); }
    const base=await frame("rice",Math.round(1+35*phase(t,0,.15)));
    ctx.drawImage(base,0,0);
    const interest=phase(t,.22,.25), enjoying=phase(t,.787,.80);
    const clean=await frame("rice",92);
    face(ctx,clean,166,254,20,23,phase(t,.075,.14));
    face(ctx,clean,261,252,28,28,phase(t,.33,.40));
    face(ctx,await frame("rice",Math.round(38+17*phase(t,.22,.36))),210,187,51,27,interest*(1-enjoying),0,2);
    const bite=phase(t,.68,.734)*(1-phase(t,.78,.793));
    if (bite>0) {
        const openMouth=make(), m=openMouth.getContext("2d");
        m.translate(211,203);m.scale(.83,.66);m.translate(-210,-194);
        m.drawImage(await frame("idle_yawn",63),0,0);
        face(ctx,openMouth,211,203,15.5,13,bite);
    }
    face(ctx,await frame("rice",Math.round(121+21*phase(t,.80,1))),210,185,50,30,enjoying,0,3);
    // Pulling fist stays on the raised handle, then moves to the side of the cooker.
    const leftReach=phase(t,.07,.16);
    const hx=mix(167,cx,leftReach), hy=mix(258,cy-26,leftReach);
    if(leftReach>0){
        sleeve(ctx,179,230,hx,hy);
    }
    if(!behind)pot(ctx,cx,cy,opening,1-phase(t,.36,.41),(t-.46)*6);
    if(!behind && t<.43){
        const grasp=1-phase(t,.355,.43);
        ctx.save();ctx.globalAlpha=grasp;oval(ctx,hx,hy,5.7,4.6,"#ffdfc8","#887269",1.1);ctx.restore();
    }
    // A spoon is collected from beside the pot, dipped in the rice and brought to her mouth.
    const scoop=phase(t,.515,.627), toMouth=phase(t,.627,.764), away=phase(t,.775,.91);
    const press=phase(t,.33,.405), raise=phase(t,.41,.52), release=phase(t,.52,.56);
    if(press>0 && release<1){
        const px=mix(262,cx+35,press)-5*raise, py=mix(255,cy-5,press)-39*raise;
        ctx.save();ctx.globalAlpha=press*(1-release);sleeve(ctx,244,232,px,py);ctx.restore();
    }
    const handOn=phase(t,.515,.56);
    const tipX=mix(mix(mix(221,163,scoop),208,toMouth),208,away);
    const tipY=mix(mix(mix(260,258,scoop),201,toMouth),251,away)-Math.sin(Math.PI*toMouth)*5;
    const handX=mix(mix(mix(247,209,scoop),240,toMouth),247,away);
    const handY=mix(mix(mix(256,244,scoop),208,toMouth),252,away);
    if(handOn>0){
        ctx.save();ctx.globalAlpha=handOn;
        sleeve(ctx,247,235,handX,handY,false);
        spoon(ctx,handX,handY,tipX,tipY,phase(t,.58,.638)*(1-phase(t,.755,.787)),1);
        ctx.restore();
    }
    return c;
}
(async()=>{
    const dest=path.join(__dirname,"pet",clipName);
    await fs.mkdir(dest,{recursive:true});
    const frames=[];
    for(let n=0;n<length;n++){
        const art=await draw(n), file=clipName+"_"+String(n+1).padStart(3,"0")+".webp";
        await fs.writeFile(path.join(dest,file),art.toBuffer("image/webp",94));
        frames.push(clipName+"/"+file);
    }
    const p=path.join(__dirname,"pet-manifest.json"),raw=await fs.readFile(p,"utf8"),data=JSON.parse(raw);
    data.clips[clipName]={frames,frameMs:42,loop:false};
    const prior=JSON.parse(raw);
    if(!prior.clips[clipName]){
        // The six 0.6 poses stay together at the end, as expected by their authoring tool.
        const at=raw.indexOf('    "dependency": {');
        if(at<0)throw Error("Missing clip insertion point");
        const entry='    "'+clipName+'": '+JSON.stringify(data.clips[clipName],null,2).replaceAll("\n","\n    ")+",\n";
        await fs.writeFile(p,raw.slice(0,at)+entry+raw.slice(at));
    } else if(JSON.stringify(prior.clips[clipName])!==JSON.stringify(data.clips[clipName])){
        throw Error("Existing meal clip has unexpected playback metadata");
    }
})().catch(error=>{console.error(error);process.exitCode=1});
