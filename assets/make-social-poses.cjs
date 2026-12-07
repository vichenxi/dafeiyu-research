// Authoring tool only. The app ships the finished RGBA frames.
// NODE_PATH=... node assets/make-social-poses.cjs /path/to/full-upstream/assets/pet
const fs = require("node:fs/promises");
const path = require("node:path");
const {createCanvas, loadImage, Path2D} = require("@napi-rs/canvas");

const root = process.argv[2];
if (!root) throw new Error("Pass the original, full assets/pet directory");
const size = {width:412,height:344};
const make = () => createCanvas(size.width,size.height);
const cached = new Map();
async function source(name, index) {
    const file = path.join(root,name,name + "_" + String(Math.round(index)).padStart(3,"0") + ".webp");
    if (!cached.has(file)) cached.set(file, await loadImage(file));
    return cached.get(file);
}
const tau = Math.PI*2;
const smooth = t => { t = Math.min(1,Math.max(0,t)); return t*t*(3-2*t); };
function clipped(c,shape,draw) {
    c.save();
    c.clip(new Path2D(shape));
    draw();
    c.restore();
}
function shape(c, data, fill, stroke, width=1.5) {
    const p = new Path2D(data);
    c.fillStyle=fill; c.fill(p);
    if (stroke) { c.strokeStyle=stroke;c.lineWidth=width;c.lineJoin="round";c.stroke(p); }
}
function gradientY(c,top,bottom,stops) {
    const g=c.createLinearGradient(0,top,0,bottom);
    for(const [position,color] of stops)g.addColorStop(position,color);
    return g;
}
// A soft join inside dark hair keeps the original face, cuffs and ink outlines intact.
function layer(c, image, mask, opacity=1, dx=0, dy=0) {
    const sub=make(), s=sub.getContext("2d");
    s.drawImage(image,dx,dy);s.globalCompositeOperation="destination-in";
    mask(s);
    c.save();c.globalAlpha=opacity;c.drawImage(sub,0,0);c.restore();
}
function bubble(c,x,y,r,opacity=1) {
    if(r<0.3||opacity<0.01)return;
    c.save();c.globalAlpha*=opacity;
    const tint=c.createRadialGradient(x-r*.35,y-r*.35,0,x,y,r);
    tint.addColorStop(0,"rgba(248,255,255,0.22)");tint.addColorStop(.72,"rgba(152,218,240,0.39)");tint.addColorStop(1,"rgba(125,197,229,0.72)");
    c.beginPath();c.arc(x,y,r,0,tau);c.fillStyle=tint;c.fill();c.strokeStyle="rgba(89,148,185,0.72)";c.lineWidth=1.2;c.stroke();
    c.beginPath();c.arc(x,y,r*.7,3.68,4.85);c.strokeStyle="rgba(255,255,255,0.94)";c.lineWidth=Math.max(1.15,r*.15);c.lineCap="round";c.stroke();
    c.restore();
}
async function dependency(c,i,t) {
    // The original crossed-arm tail slap includes a full wag. Soften the brow with
    // a front-facing, open-eyed smile; hands, tail, feet and costume stay original.
    const tail=await source("tail_slap",12+66*(1-Math.cos(t*tau*2))*.5);
    c.drawImage(tail,0,0);
    // The earth-colored kick-up and the blue tail overlap the same bounding
    // box. Trim to the tail's ink on each scanline rather than clipping its tip.
    const dust=c.getImageData(304,285,96,48);
    for(let y=0;y<dust.height;y++){
        let lastBlue=-1;
        for(let x=0;x<dust.width;x++){
            const j=(y*dust.width+x)*4;
            const [r,g,b,a]=dust.data.subarray(j,j+4);
            if(a>34 && b-g>8 && b-r>14)lastBlue=x;
        }
        for(let x=lastBlue+2;x<dust.width;x++)dust.data[(y*dust.width+x)*4+3]=0;
    }
    c.putImageData(dust,304,285);
    const smile=await source("click_happy",38+18*(1-Math.cos(t*tau))*.5);
    layer(c,smile,s=>{
        s.translate(207,189);s.scale(1.4,1);
        const g=s.createRadialGradient(0,0,23,0,0,36);
        g.addColorStop(0,"white");g.addColorStop(.75,"white");g.addColorStop(1,"transparent");
        s.fillStyle=g;s.fillRect(-36,-36,72,72);
    });
}
function steam(c, x,y,mirror,phase) {
    const p=(phase%1+1)%1;
    const alpha=Math.sin(Math.PI*p);
    if(alpha<.02)return;
    c.save();c.translate(x+mirror*22*p,y-25*p);c.scale(mirror*(.55+.55*p),.55+.55*p);c.globalAlpha=alpha*.96;
    shape(c,"M-9 6 Q-14 4 -12 -2 Q-15 -10 -6 -11 Q-4 -18 3 -16 Q11 -17 13 -9 Q23 -6 17 1 Q16 7 8 7 L-9 6Z","#fff9f0","#ab9ba8",1.55);
    shape(c,"M-15 6 Q-20 7 -23 14 Q-17 10 -13 10Z","#fff9f0","#ab9ba8",1);
    c.restore();
}
async function angry(c,i,t) {
    // Only the frontal, hands-on-hips take; the source's later turn-away is separate.
    const pose=await source("click_angry",2+18*(1-Math.cos(2*tau*t))*.5);
    const lean=smooth(t/.18)*(1-.45*smooth((t-.83)/.17));
    const shake=Math.sin(t*tau*4)*Math.sin(Math.PI*t)*1.6;
    c.save();c.translate(207+shake,329);c.scale(1+.035*lean,1-.07*lean);c.transform(1,0,-.017*lean,1,0,0);
    c.drawImage(pose,-207,-329);c.restore();
    steam(c,119,176,-1,t*2.15);
    steam(c,304,175,1,t*2.15+.14);
}
async function sleepy(c,i,t) {
    const rub=.5-.5*Math.cos(3*tau*t);
    const base=await source("idle_yawn",21+4*rub);
    c.drawImage(base,0,0);
    const eye=await source("idle_yawn",117+22*rub);
    layer(c,eye,s=>{
        const g=s.createLinearGradient(187,0,207,0);
        g.addColorStop(0,"white");g.addColorStop(1,"transparent");
        s.fillStyle=g;s.fillRect(0,0,207,344);
    },smooth(t/.19));
    for(let j=0;j<3;j++){
        const p=(t*1.8+j/3)%1;
        bubble(c,254+26*p,95-48*p,(3+6*p),Math.sin(Math.PI*p)*smooth(t/.18));
    }
}
async function yawn(c,i,t) {
    c.drawImage(await source("idle_yawn",17+i),0,0);
}
// Shape excludes floating hearts from the source jump while preserving
// the hair tuft, ear fins and both original open palms.
const welcomeMatte="M105 190 Q110 150 126 140 L125 129 Q130 96 150 75 Q161 59 173 48 L181 42 Q190 11 216 26 L232 38 Q248 43 262 54 Q288 72 295 114 L322 143 Q332 150 326 154 L351 178 L359 317 L90 317Z";
async function welcome(c,i,t) {
    const beats=t*tau*3;
    const bob=(1-Math.cos(beats*2))*.5;
    const grow=.75+.28*smooth(t/.8);
    const sprite=await source("click_happy",126);
    const cut=make(), k=cut.getContext("2d");
    clipped(k,welcomeMatte,()=>k.drawImage(sprite,0,0));
    // Retain the outstretched hands, replacing only the jumping face with the
    // original starry-eye smile. Neck and jaw move with the source.
    const open=await source("success",33);
    layer(k,open,s=>{
        s.fillStyle="white";s.beginPath();s.ellipse(209,131,43,16,0,0,tau);s.fill();
    },1,-1,-51);
    c.save();c.translate(206+Math.sin(beats)*1.6,323-bob*7);c.scale(grow,grow);c.translate(-206,-281);
    // Keep the scalloped hem and tail still. A smooth displacement field
    // below the hem alternates the feet without cutting the middle of the skirt.
    const gait=make(), g=gait.getContext("2d");
    g.drawImage(cut,0,0,412,257,0,0,412,257);
    for(let x=0;x<412;x++){
        const footWeight=smooth((x-176)/12)*smooth((251-x)/12);
        const side=1-2*smooth((x-205)/12);
        const stride=1+.42*Math.sin(beats)*side*footWeight;
        g.drawImage(cut,x,257,1,49,x,257,1,49*stride);
    }
    c.drawImage(gait,0,0);
    c.restore();
}
function quilt(c,rise,breath) {
    if(rise<=0)return;
    c.save();c.translate(0,321);c.scale(1,Math.max(.005,rise));c.translate(0,-321+breath);
    const outline="M141 294 Q145 277 158 265 Q168 257 178 259 Q193 263 208 261 Q230 256 243 260 Q255 263 263 275 Q273 283 279 300 Q284 308 288 314 Q277 324 256 322 Q234 324 219 321 Q196 327 177 322 Q159 326 143 320 Q134 320 129 314Z";
    const g=gradientY(c,253,323,[[0,"#c1ebed"],[.32,"#96ccd7"],[.77,"#7aafc2"],[1,"#7299b0"]]);
    shape(c,outline,g,"#545375",2);
    clipped(c,outline,()=>{
        for(let row=0;row<3;row++) for(let col=0;col<6;col++){
            const x=143+col*28+row%2*11,y=272+row*19;
            c.save();c.translate(x,y);c.rotate(.18);
            shape(c,"M0 -3 Q1 -1 3 -1 Q2 0 2 3 L0 2 L-2 3 L-2 0 L-3 -1 Q-1 -1 0 -3Z","#f4e6b9");c.restore();
        }
        shape(c,"M155 263 Q167 253 179 257 Q204 263 228 255 Q245 251 254 263 L260 273 Q248 263 234 266 Q204 273 177 266 Q167 263 153 274Z","#d2eef0","#79a8bc",1.2);
        for(const d of ["M155 279 Q153 290 144 303","M171 291 Q170 302 162 313","M260 286 Q261 297 271 309","M235 302 Q242 313 249 315"]){
            const q=new Path2D(d);c.strokeStyle="#7299b2";c.lineWidth=1.1;c.stroke(q);
        }
    });
    c.restore();
}
async function blanketSleep(c,i,t) {
    // Take the original sit-down into its stable resting pose. Keep its terminal
    // frame asleep so both hold-last-frame and interrupted playback are coherent.
    const sourceFrame=11+60*smooth(t/.56)+3*Math.sin(t*tau*2)*smooth((t-.5)/.3);
    c.drawImage(await source("nap",sourceFrame),0,0);
    const rise=smooth((t-.26)/.44);
    quilt(c,rise,1.2*Math.sin(t*tau*2)*rise);
    // The interactive nose bubble is painted by the native view over this clean pose.
}
const recipes={dependency:[68,dependency],angry:[57,angry],sleepy:[64,sleepy],yawn:[86,yawn],welcome:[58,welcome],blanket_sleep:[84,blanketSleep]};
(async()=>{
    const manifestPath=path.join(__dirname,"pet-manifest.json");
    const raw=await fs.readFile(manifestPath,"utf8");
    const manifest=JSON.parse(raw);
    for(const [name,[length,render]] of Object.entries(recipes)){
        const dir=path.join(__dirname,"pet",name);
        await fs.mkdir(dir,{recursive:true});
        const frames=[];
        for(let i=0;i<length;i++){
            const canvas=make(), ctx=canvas.getContext("2d");
            await render(ctx,i,i/(length-1));
            const filename=name+"_"+String(i+1).padStart(3,"0")+".webp";
            await fs.writeFile(path.join(dir,filename),canvas.toBuffer("image/webp",94));
            frames.push(name+"/"+filename);
        }
        manifest.clips[name]={frames,frameMs:42,loop:false};
        console.log(name,length);
    }
    if (JSON.stringify(manifest)===JSON.stringify(JSON.parse(raw))) return;
    const end=raw.indexOf('\n  },\n  "stateMap"');
    if(end<0)throw new Error("Unexpected clips section");
    const old=raw.indexOf(',\n    "dependency": {');
    const start=old<0?end:old;
    const additions=Object.keys(recipes).map(name=>{
        const entry=JSON.stringify(manifest.clips[name],null,2).replaceAll("\n","\n    ");
        return ',\n    "'+name+'": '+entry;
    }).join("");
    const output=raw.slice(0,start)+additions+raw.slice(end);
    if(JSON.stringify(JSON.parse(output))!==JSON.stringify(manifest))throw new Error("Manifest preservation failure");
    await fs.writeFile(manifestPath,output);
})().catch(e=>{console.error(e);process.exitCode=1;});
