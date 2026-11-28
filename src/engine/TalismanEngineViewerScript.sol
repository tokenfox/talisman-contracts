// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// @title TalismanEngineViewerScript
/// @notice The script behind {TalismanEngineV1}'s HTML viewer, stored as an
///         SSTORE2 blob.
/// @dev Reads the scene from the page's `E` object and draws it into
///      `#engine`. Lighting, projection, culling and the image's gradient
///      layers mirror the engine's Solidity in floating point. WebGL blends
///      corner colours exactly and resolves overlaps per pixel when `E.vw.dt`
///      is set; the Canvas2D fallback, and every wireframe, draws the image's
///      layers and edge pieces instead, adding the corner layers the way the
///      image does where a blend needs them. A drag turns the mesh by how far
///      the pointer moves, not where it is, and follows the pointer outside
///      the viewer (and outside a frame holding it) until it is released.
///
///      The canvas holds the finished picture: an opaque background is
///      painted into it and the inversion applied to it (colours inverted on
///      upload in WebGL, a closing `difference` fill in Canvas2D), so a
///      captured frame matches the page. Only a transparent background
///      leaves the inversion to the page's CSS.
///
///      For recording, `window.TalismanEngine.frame(radians)` turns the mesh
///      to that angle about the camera's up axis (from its initial pose),
///      draws it at once and returns the canvas; from the first call the
///      viewer stops spinning on its own. Capture the canvas before yielding
///      to the event loop, or set `preserveDrawingBuffer`: a WebGL canvas may
///      be cleared once composited. The mesh turns about the world origin; the camera and
///      the light stay put.
///
///      For tools layered over the viewer, such as {TalismanEngineInspectorScript}:
///      `state()` returns `{backend, forced, faces, drawn, pieces, cull, flat}`
///      (`backend` is `'webgl'` or `'2d'`, `forced` is whether Canvas2D was
///      asked for, `drawn` the faces left after culling, `pieces` what the
///      Canvas2D drawing cut them into and 0 on WebGL, `cull` `'none'`,
///      `'back'` or `'front'`); `set({backend, cull, flat})` takes any of
///      `'webgl'` or `'2d'`, whether the style's culling applies, and whether
///      the lighting is flat (each face one colour, lit by the same light
///      without wrap, highlight or rim, as per-face lighting reads), then
///      redraws and
///      returns the new state (with the style's culling lifted, faces turned
///      away are drawn before faces turned toward the camera, which orders a
///      closed convex mesh exactly); `onDraw(fn)` calls `fn(state)` after every
///      draw. None of these is saved.
library TalismanEngineViewerScript {
    string internal constant JS = "(function(){" "var box=document.getElementById('engine');"
        "function sub(a,b){return[a[0]-b[0],a[1]-b[1],a[2]-b[2]];}"
        "function add(a,b){return[a[0]+b[0],a[1]+b[1],a[2]+b[2]];}"
        "function dot(a,b){return a[0]*b[0]+a[1]*b[1]+a[2]*b[2];}"
        "function crs(a,b){return[a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]];}"
        "function nrm(a){var l=Math.hypot(a[0],a[1],a[2]);return l?[a[0]/l,a[1]/l,a[2]/l]:a;}"
        "function neg(a){return[-a[0],-a[1],-a[2]];}" "function mu(a,i){i=i||0;return[a[i]/1e6,a[i+1]/1e6,a[i+2]/1e6];}"
        "function qM(a,b){return[a[3]*b[0]+a[0]*b[3]+a[1]*b[2]-a[2]*b[1],a[3]*b[1]-a[0]*b[2]+a[1]*b[3]+a[2]*b[0],a[3]*b[2]+a[0]*b[1]-a[1]*b[0]+a[2]*b[3],a[3]*b[3]-a[0]*b[0]-a[1]*b[1]-a[2]*b[2]];}"
        "function qN(q){var l=Math.hypot(q[0],q[1],q[2],q[3])||1;return[q[0]/l,q[1]/l,q[2]/l,q[3]/l];}"
        "function qR(q,v){var x=q[0],y=q[1],z=q[2],w=q[3];var ix=w*v[0]+y*v[2]-z*v[1],iy=w*v[1]+z*v[0]-x*v[2],iz=w*v[2]+x*v[1]-y*v[0],iw=-x*v[0]-y*v[1]-z*v[2];"
        "return[ix*w+iw*-x+iy*-z-iz*-y,iy*w+iw*-y+iz*-x-ix*-z,iz*w+iw*-z+ix*-y-iy*-x];}"
        "function ipw(x,n){var r=1;while(n>0){if(n&1)r*=x;x*=x;n>>=1;}return r;}"
        "function rgb(c){return[(c>>16)&255,(c>>8)&255,c&255];}"
        "var NV=E.v.length/3,V=[];for(var i=0;i<NV;i++)V.push(mu(E.v,i*3));"
        "var FI=E.f,NF=FI.length/3,C=E.c.map(rgb),NM=E.nm,NN=[];for(var i=0;i<E.n.length/3;i++)NN.push(mu(E.n,i*3));"
        "var cam=E.cam,eye=mu(cam.e),fw=nrm(sub(mu(cam.t),eye)),rt=nrm(crs(fw,nrm(mu(cam.u)))),up=crs(rt,fw);"
        "var persp=cam.p===0,focal=persp?1/Math.tan(cam.fov*Math.PI/360):1,ext=cam.ex/1e6,near=cam.n/1e6;"
        "var L=E.l,lv=mu(L.v),lfd=L.fd/1e6,sh=E.s,LC=rgb(sh.lc),HC=rgb(sh.hc),st=E.st,vw=E.vw;"
        "function toLight(p){if(L.k===0)return{d:nrm(neg(lv)),f:1};var t=sub(lv,p),dl=Math.hypot(t[0],t[1],t[2]);"
        "var f=1;if(lfd>0)f=dl?Math.min(lfd/dl,L.fm):L.fm;return{d:dl?[t[0]/dl,t[1]/dl,t[2]/dl]:t,f:f};}"
        "function shade(p,n,b){var v=persp?nrm(sub(eye,p)):neg(fw);if(sh.sd===1&&dot(n,v)<0)n=neg(n);"
        "var tl=toLight(p),l=tl.d,nl=dot(n,l);if(sh.sd===2&&nl<0)nl=-nl;"
        "var wr=flat?0:sh.wr,d=(nl+wr)/(1+wr);d=d<0?0:d*tl.f;var w=Math.min(1,Math.max(0,sh.em+sh.df*d)),a=sh.al+sh.dl*d;"
        "var c=[b[0]*w+LC[0]*a,b[1]*w+LC[1]*a,b[2]*w+LC[2]*a],s=0;"
        "if(sh.sp&&!flat){var nh=dot(n,nrm(add(l,v)));if(nh>0)s+=sh.sp*ipw(nh,sh.sh);}"
        "if(sh.rm&&!flat){s+=sh.rm*ipw(1-Math.max(0,dot(n,v)),sh.rp);}"
        "if(s>0){if(sh.ho)s=Math.min(1,s);for(var k=0;k<3;k++){var h=HC[k]+(b[k]-HC[k])*sh.ht;c[k]=sh.ho?c[k]+(h-c[k])*s:c[k]+h*s;}}"
        "for(var k=0;k<3;k++){c[k]=Math.round(c[k]);c[k]=c[k]<0?0:c[k]>255?255:c[k];}return c;}"
        "function fnorm(a,b,c){return nrm(crs(sub(b,a),sub(c,a)));}"
        "var rotQ=[0,0,0,1],W=1,H=1,S=1,DPR=1,flat=false,g0=st.g,cull0=st.cull,drawn=0,pieces=0,subs=[],BG=st.bg?st.bg.map(rgb):null;"
        "function ink(a,c){for(var k=0;k<3;k++)a.push(st.inv?1-c[k]/255:c[k]/255);}"
        "function bf(x,y){return cull0&&!st.cull?y.bk-x.bk:0;}"
        "function frame(){var P=new Array(NV);for(var i=0;i<NV;i++)P[i]=qR(rotQ,V[i]);var out=[],zlo=1e30,zhi=-1e30;"
        "for(var f=0;f<NF;f++){var ix=[FI[f*3],FI[f*3+1],FI[f*3+2]],a=P[ix[0]],b=P[ix[1]],c=P[ix[2]],n=fnorm(a,b,c);"
        "if(!n[0]&&!n[1]&&!n[2])continue;"
        "var fr=(persp?dot(sub(a,eye),n):dot(fw,n))<0;if(st.cull&&(st.cull===1)!==fr)continue;"
        "var s=[],z=[],ok=true;for(var k=0;k<3;k++){var d=sub(P[ix[k]],eye),q=[dot(d,rt),dot(d,up),dot(d,fw)];"
        "if(q[2]<near||(persp&&q[2]===0)){ok=false;break;}var sx=persp?focal*q[0]/q[2]:q[0]/ext,sy=persp?focal*q[1]/q[2]:q[1]/ext;"
        "s.push([W/2+sx*S,H/2-sy*S]);z.push(q[2]);}if(!ok)continue;for(var k=0;k<3;k++){if(z[k]<zlo)zlo=z[k];if(z[k]>zhi)zhi=z[k];}"
        "var col=[];for(var k=0;k<3;k++){var sn=NM===0?n:qR(rotQ,NM===1?NN[f]:NN[ix[k]]);col.push(shade(P[ix[k]],sn,E.cm?C[ix[k]]:C[f]));}"
        "out.push({s:s,z:z,zm:(z[0]+z[1]+z[2])/3,c:col,f:f,ix:ix,bk:fr?0:1});}"
        "out.sort(function(x,y){return bf(x,y)||y.zm-x.zm||x.f-y.f;});out.zlo=zlo;out.zhi=zhi;return out;}"
        "function same(x,y){return x[0]===y[0]&&x[1]===y[1]&&x[2]===y[2];}"
        "function mean(c){return[Math.round((c[0][0]+c[1][0]+c[2][0])/3),Math.round((c[0][1]+c[1][1]+c[2][1])/3),Math.round((c[0][2]+c[1][2]+c[2][2])/3)];}"
        "function css(c,a){return'rgba('+c[0]+','+c[1]+','+c[2]+','+(a===undefined?1:a)+')';}"
        "function d2(x,y){var r=x[0]-y[0],g=x[1]-y[1],b=x[2]-y[2];return r*r+g*g+b*b;}"
        "function ramp(s,t){var x=[s[0][0],s[1][0],s[2][0]],y=[s[0][1],s[1][1],s[2][1]];"
        "var det=(x[1]-x[0])*(y[2]-y[0])-(x[2]-x[0])*(y[1]-y[0]);if(!det)return null;"
        "var a=((t[1]-t[0])*(y[2]-y[0])-(t[2]-t[0])*(y[1]-y[0]))/det,b=((x[1]-x[0])*(t[2]-t[0])-(x[2]-x[0])*(t[1]-t[0]))/det,g=Math.hypot(a,b);"
        "if(!g)return null;a/=g;b/=g;var lo=0,hi=0,sl=x[0]*a+y[0]*b,shi=sl;"
        "for(var k=1;k<3;k++){var v=x[k]*a+y[k]*b;if(v<sl){sl=v;lo=k;}if(v>shi){shi=v;hi=k;}}"
        "if(t[lo]===t[hi])return null;return{x1:a*sl,y1:b*sl,x2:a*shi,y2:b*shi,lo:lo,hi:hi};}"
        "function layers(t){var c=t.c,s=t.s;if(!st.g||(same(c[0],c[1])&&same(c[1],c[2])))return{base:css(mean(c))};"
        "var p=[[0,1,2],[1,2,0],[2,0,1]],dd=[d2(c[0],c[1]),d2(c[1],c[2]),d2(c[2],c[0])],w=0;"
        "if(dd[1]>dd[0]&&dd[1]>=dd[2])w=1;else if(dd[2]>dd[0]&&dd[2]>dd[1])w=2;var A=p[w][0],B=p[w][1],T=p[w][2];"
        "var ab=sub(c[B],c[A]),k=dot(sub(c[T],c[A]),ab)/dot(ab,ab),ln=[];ln[A]=c[A];ln[B]=c[B];"
        "ln[T]=[0,1,2].map(function(i){return Math.round(c[A][i]+ab[i]*k);});"
        "var fld=[];fld[A]=0;fld[B]=1;fld[T]=k;var r=ramp(s,fld),base;"
        "if(r&&!same(ln[r.lo],ln[r.hi])){base=ctx.createLinearGradient(r.x1,r.y1,r.x2,r.y2);base.addColorStop(0,css(ln[r.lo]));base.addColorStop(1,css(ln[r.hi]));}"
        "else base=css(mean(ln));var over=null,off=Math.max(Math.abs(c[T][0]-ln[T][0]),Math.abs(c[T][1]-ln[T][1]),Math.abs(c[T][2]-ln[T][2]));"
        "if(off>=2){var ex=s[B][0]-s[A][0],ey=s[B][1]-s[A][1],e=ex*ex+ey*ey;if(e){var al=((s[T][0]-s[A][0])*ex+(s[T][1]-s[A][1])*ey)/e;"
        "over=ctx.createLinearGradient(s[T][0],s[T][1],s[A][0]+ex*al,s[A][1]+ey*al);over.addColorStop(0,css(c[T]));over.addColorStop(1,css(c[T],0));}}"
        "var exa=null;if(over){exa=[];for(var q=0;q<3;q++){var u=(q+1)%3,v=(q+2)%3,fx=s[v][0]-s[u][0],fy=s[v][1]-s[u][1],fe=fx*fx+fy*fy,fa=((s[q][0]-s[u][0])*fx+(s[q][1]-s[u][1])*fy)/fe;"
        "var g=ctx.createLinearGradient(s[q][0],s[q][1],s[u][0]+fx*fa,s[u][1]+fy*fa);g.addColorStop(0,css(c[q]));g.addColorStop(1,css([0,0,0]));exa.push(g);}}"
        "return{base:base,over:over,ex:exa};}" "var cv,gl,ctx,prog,aP,aC,bP,bC,force2d=false;"
        "function setup(){if(cv)box.removeChild(cv);cv=document.createElement('canvas');box.appendChild(cv);gl=null;ctx=null;"
        "if(!force2d&&!st.wf){var o={antialias:true,alpha:!BG,premultipliedAlpha:true,depth:true,preserveDrawingBuffer:!!vw.pdb};"
        "try{gl=cv.getContext('webgl',o)||cv.getContext('experimental-webgl',o);}catch(e){gl=null;}}"
        "if(gl){var vs=gl.createShader(gl.VERTEX_SHADER);gl.shaderSource(vs,'attribute vec3 a;attribute vec3 c;varying vec3 v;void main(){v=c;gl_Position=vec4(a,1.0);}');gl.compileShader(vs);"
        "var fs=gl.createShader(gl.FRAGMENT_SHADER);gl.shaderSource(fs,'precision mediump float;varying vec3 v;void main(){gl_FragColor=vec4(v,1.0);}');gl.compileShader(fs);"
        "prog=gl.createProgram();gl.attachShader(prog,vs);gl.attachShader(prog,fs);gl.linkProgram(prog);gl.useProgram(prog);"
        "aP=gl.getAttribLocation(prog,'a');aC=gl.getAttribLocation(prog,'c');bP=gl.createBuffer();bC=gl.createBuffer();}"
        "else ctx=cv.getContext('2d',{alpha:!BG});resize();}"
        "function resize(){DPR=window.devicePixelRatio||1;W=Math.max(1,Math.round((box.clientWidth||st.size)*DPR));H=Math.max(1,Math.round((box.clientHeight||st.size)*DPR));"
        "S=Math.min(W,H)/2;cv.width=W;cv.height=H;if(gl)gl.viewport(0,0,W,H);}"
        "function drawGl(fr){var pa=[],ca=[],span=(fr.zhi-fr.zlo)||1;"
        "if(BG){pa.push(-1,1,.99,1,1,.99,-1,-1,.99,1,1,.99,1,-1,.99,-1,-1,.99);[0,0,1,0,1,1].forEach(function(j){ink(ca,BG[j]);});}"
        "for(var i=0;i<fr.length;i++){var t=fr[i],c=st.g?t.c:[mean(t.c),mean(t.c),mean(t.c)];"
        "for(var k=0;k<3;k++){pa.push(t.s[k][0]*2/W-1,1-t.s[k][1]*2/H,vw.dt?((t.z[k]-fr.zlo)/span)*1.8-0.9:0);ink(ca,c[k]);}}"
        "gl.clearColor(0,0,0,0);gl.clearDepth(1);gl.clear(gl.COLOR_BUFFER_BIT|gl.DEPTH_BUFFER_BIT);"
        "if(vw.dt){gl.enable(gl.DEPTH_TEST);gl.depthFunc(gl.LEQUAL);}else gl.disable(gl.DEPTH_TEST);"
        "gl.bindBuffer(gl.ARRAY_BUFFER,bP);gl.bufferData(gl.ARRAY_BUFFER,new Float32Array(pa),gl.DYNAMIC_DRAW);gl.enableVertexAttribArray(aP);gl.vertexAttribPointer(aP,3,gl.FLOAT,false,0,0);"
        "gl.bindBuffer(gl.ARRAY_BUFFER,bC);gl.bufferData(gl.ARRAY_BUFFER,new Float32Array(ca),gl.DYNAMIC_DRAW);gl.enableVertexAttribArray(aC);gl.vertexAttribPointer(aC,3,gl.FLOAT,false,0,0);"
        "gl.drawArrays(gl.TRIANGLES,0,pa.length/3);}"
        "function conflicts(fr){var b=fr.map(function(t){var xs=t.s.map(function(p){return p[0];}),ys=t.s.map(function(p){return p[1];});"
        "return[Math.min.apply(0,xs),Math.max.apply(0,xs),Math.min.apply(0,ys),Math.max.apply(0,ys),Math.min.apply(0,t.z),Math.max.apply(0,t.z)];}),c=fr.map(function(){return false;});"
        "for(var i=0;i<fr.length;i++)for(var j=i+1;j<fr.length;j++){var a=b[i],d=b[j],fi=fr[i].ix,fj=fr[j].ix;"
        "if(a[0]<d[1]&&d[0]<a[1]&&a[2]<d[3]&&d[2]<a[3]&&a[4]<d[5]&&d[4]<a[5]&&fi.indexOf(fj[0])<0&&fi.indexOf(fj[1])<0&&fi.indexOf(fj[2])<0&&overlap(fr[i].s,fr[j].s)){c[i]=true;c[j]=true;}}return c;}"
        "function span(t,nx,ny){var v=t.map(function(p){return p[0]*nx+p[1]*ny;});return[Math.min.apply(0,v),Math.max.apply(0,v)];}"
        "function overlap(A,B){var k1=S/(st.size/2);for(var s=0;s<2;s++){var P=s?B:A,Q=s?A:B;for(var k=0;k<3;k++){var j=(k+1)%3,nx=P[j][1]-P[k][1],ny=P[k][0]-P[j][0],a=span(P,nx,ny),b=span(Q,nx,ny),m=k1*Math.hypot(nx,ny);if(a[1]-b[0]<=m||b[1]-a[0]<=m)return false;}}return true;}"
        "function grow(p,d){var sd=[0,1,2].map(function(k){var j=(k+1)%3,o=(k+2)%3;return Math.hypot(p[o][0]-p[j][0],p[o][1]-p[j][1]);}),per=sd[0]+sd[1]+sd[2];"
        "var a2=Math.abs((p[1][0]-p[0][0])*(p[2][1]-p[0][1])-(p[2][0]-p[0][0])*(p[1][1]-p[0][1]));if(!per||!a2)return p;"
        "var ix=(sd[0]*p[0][0]+sd[1]*p[1][0]+sd[2]*p[2][0])/per,iy=(sd[0]*p[0][1]+sd[1]*p[1][1]+sd[2]*p[2][1])/per,sc=Math.min(5,1+d*per/a2);"
        "return p.map(function(q){return[ix+(q[0]-ix)*sc,iy+(q[1]-iy)*sc];});}"
        "function path(s){ctx.beginPath();ctx.moveTo(s[0][0],s[0][1]);ctx.lineTo(s[1][0],s[1][1]);ctx.lineTo(s[2][0],s[2][1]);ctx.closePath();}"
        "function draw2d(fr){ctx.setTransform(1,0,0,1,0,0);ctx.clearRect(0,0,W,H);var k=S/(st.size/2),lw=st.sw*k;"
        "if(BG){var bg=ctx.createLinearGradient(0,0,0,H);bg.addColorStop(0,css(BG[0]));bg.addColorStop(1,css(BG[1]));ctx.fillStyle=bg;ctx.fillRect(0,0,W,H);}"
        "if(st.wf){ctx.lineCap='round';ctx.lineWidth=lw;var ps=[];for(var i=0;i<fr.length;i++){var t=fr[i];for(var e=0;e<3;e++){var j=(e+1)%3,p=t.s[e],q=t.s[j];"
        "var paint;if(!st.g)paint=css(mean(t.c));else if(same(t.c[e],t.c[j]))paint=css(t.c[e]);else{paint=ctx.createLinearGradient(p[0],p[1],q[0],q[1]);paint.addColorStop(0,css(t.c[e]));paint.addColorStop(1,css(t.c[j]));}"
        "var n=st.ps?Math.min(st.mp,Math.floor(Math.hypot(q[0]-p[0],q[1]-p[1])/(st.ps*k))+1):1;"
        "for(var m=0;m<n;m++)ps.push({z:(t.z[e]*(2*n-2*m-1)+t.z[j]*(2*m+1))/(2*n),o:ps.length,a:[p[0]+(q[0]-p[0])*m/n,p[1]+(q[1]-p[1])*m/n],b:[p[0]+(q[0]-p[0])*(m+1)/n,p[1]+(q[1]-p[1])*(m+1)/n],paint:paint,bk:t.bk});}}"
        "ps.sort(function(x,y){return bf(x,y)||y.z-x.z||x.o-y.o;});pieces=ps.length;"
        "for(var i=0;i<ps.length;i++){ctx.strokeStyle=ps[i].paint;ctx.beginPath();ctx.moveTo(ps[i].a[0],ps[i].a[1]);ctx.lineTo(ps[i].b[0],ps[i].b[1]);ctx.stroke();}return;}"
        "var ls=fr.map(layers),pc=[],cut=st.ps?conflicts(fr):[];for(var i=0;i<fr.length;i++){var t=fr[i],n=1;"
        "if(cut[i])for(var e=0;e<3;e++){var q=t.s[(e+1)%3],p=t.s[e];n=Math.max(n,Math.min(st.mp,Math.floor(Math.hypot(q[0]-p[0],q[1]-p[1])/(st.ps*k))+1));}"
        "pc.push({z:n>1?Math.max(t.z[0],t.z[1],t.z[2]):t.zm,o:pc.length,s:t.s,f:t.s,l:ls[i],w:1,bk:t.bk});if(n>1)for(var r=0;r<n;r++)for(var c=0;c<2*(n-r)-1;c++){var up=c<n-r,cc=up?c:c-(n-r),rs=up?[r,r+1,r]:[r+1,r+1,r],cs=up?[cc,cc,cc+1]:[cc,cc+1,cc+1];"
        "var u=(3*r+(up?1:2))/(3*n),v=(3*cc+(up?1:2))/(3*n),pts=[];for(var m=0;m<3;m++){var a=rs[m]/n,b=cs[m]/n;pts.push([t.s[0][0]+(t.s[1][0]-t.s[0][0])*a+(t.s[2][0]-t.s[0][0])*b,t.s[0][1]+(t.s[1][1]-t.s[0][1])*a+(t.s[2][1]-t.s[0][1])*b]);}pts=grow(pts,0.5*k);"
        "pc.push({z:t.z[0]+(t.z[1]-t.z[0])*u+(t.z[2]-t.z[0])*v,o:pc.length,s:pts,f:t.s,l:ls[i],bk:t.bk});}}"
        "pc.sort(function(x,y){return bf(x,y)||y.z-x.z||x.o-y.o;});pieces=pc.length;"
        "ctx.lineJoin='round';ctx.lineWidth=lw;for(var i=0;i<pc.length;i++){var P=pc[i];ctx.save();if(!P.w){path(P.s);ctx.clip();}path(P.f);"
        "if(P.l.ex){path(grow(P.f,0.5*k));for(var q=0;q<3;q++){ctx.globalCompositeOperation=q?'lighter':'source-over';ctx.fillStyle=P.l.ex[q];ctx.fill();}ctx.restore();continue;}"
        "ctx.fillStyle=P.l.base;ctx.fill();if(P.l.over){ctx.fillStyle=P.l.over;ctx.fill();}"
        "if(st.sm){ctx.strokeStyle=P.l.base;ctx.stroke();if(P.l.over){ctx.strokeStyle=P.l.over;ctx.stroke();}}ctx.restore();}}"
        "function state(){return{backend:gl?'webgl':'2d',forced:force2d,faces:NF,drawn:drawn,pieces:pieces,cull:['none','back','front'][st.cull],flat:flat};}"
        "function fin(){if(st.inv){ctx.setTransform(1,0,0,1,0,0);ctx.globalCompositeOperation='difference';ctx.fillStyle='#fff';ctx.fillRect(0,0,W,H);ctx.globalCompositeOperation='source-over';}}"
        "function render(){var fr=frame();drawn=fr.length;if(gl){drawGl(fr);pieces=0;}else{draw2d(fr);fin();}var s=state();for(var i=0;i<subs.length;i++)subs[i](s);}"
        "setup();render();var held=false;"
        "window.TalismanEngine={frame:function(a){held=true;var ax=nrm(mu(cam.u)),s=Math.sin(a/2);rotQ=[ax[0]*s,ax[1]*s,ax[2]*s,Math.cos(a/2)];render();return cv;},"
        "state:state,set:function(o){if('backend' in o){force2d=o.backend==='2d';setup();}if('cull' in o)st.cull=o.cull?cull0:0;if('flat' in o){flat=!!o.flat;st.g=flat?0:g0;}render();return state();},"
        "onDraw:function(f){subs.push(f);}};" "if(vw.orbit){var down=null,lx=0,ly=0;"
        "box.addEventListener('pointerdown',function(e){down=e.pointerId;lx=e.clientX;ly=e.clientY;box.style.cursor='grabbing';"
        "if(box.setPointerCapture){try{box.setPointerCapture(e.pointerId);}catch(x){}}e.preventDefault();});"
        "window.addEventListener('pointermove',function(e){if(down===null||e.pointerId!==down)return;var r=box.getBoundingClientRect(),m=Math.min(r.width,r.height)/2||1;"
        "var dx=e.clientX-lx,dy=e.clientY-ly;lx=e.clientX;ly=e.clientY;var th=Math.hypot(dx,dy)/m;if(!th)return;"
        "var ax=[dy/(th*m),dx/(th*m),0],aw=nrm([ax[0]*rt[0]+ax[1]*up[0],ax[0]*rt[1]+ax[1]*up[1],ax[0]*rt[2]+ax[1]*up[2]]),s=Math.sin(th/2);"
        "rotQ=qN(qM([aw[0]*s,aw[1]*s,aw[2]*s,Math.cos(th/2)],rotQ));render();});"
        "function end(e){if(down===null||(e&&e.pointerId!==undefined&&e.pointerId!==down))return;down=null;box.style.cursor='grab';}"
        "window.addEventListener('pointerup',end);window.addEventListener('pointercancel',end);window.addEventListener('blur',function(){end();});}"
        "if(vw.ar){var spin=true,idle=null,t0=performance.now(),last=null,axis=nrm(mu(cam.u));"
        "function tick(now){if(!spin||held){last=null;return;}requestAnimationFrame(tick);var dt=last===null?0:(now-last)/1000;last=now;"
        "var k=1;if(vw.sd>0||vw.se>0){var x=(now-t0-vw.sd)/(vw.se||1);k=x<=0?0:x>=1?1:x*x*(3-2*x);}"
        "var th=vw.spd*k*dt;if(th){var s=Math.sin(th/2);rotQ=qN(qM([axis[0]*s,axis[1]*s,axis[2]*s,Math.cos(th/2)],rotQ));render();}}"
        "function rest(){clearTimeout(idle);idle=setTimeout(function(){if(!spin&&!held){spin=true;t0=performance.now()-vw.sd;requestAnimationFrame(tick);}},5000);}"
        "box.addEventListener('pointerdown',function(){spin=false;clearTimeout(idle);});window.addEventListener('pointerup',rest);window.addEventListener('pointercancel',rest);requestAnimationFrame(tick);}"
        "window.addEventListener('resize',function(){resize();render();});" "})();";
}
