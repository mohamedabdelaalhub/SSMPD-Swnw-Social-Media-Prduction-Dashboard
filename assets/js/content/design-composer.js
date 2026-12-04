/* Fixed Sono overlay. All lettering is rendered locally with the video fonts. */
(function () {
  'use strict';
  var base = new URL('../../', document.currentScript.src);
  var fonts;
  var overlayPromise,whiteFooterPromise;
  var logoCache=new Map();
  async function logoImage(path){var cached=logoCache.get(path);if(cached&&cached.until>Date.now())return cached.promise;var promise=window.SSMPDDb.getBrandLogoUrl(path).then(loadImage);logoCache.set(path,{until:Date.now()+300000,promise:promise});try{return await promise;}catch(e){logoCache.delete(path);throw e;}}
  function loadImage(url) {
    return new Promise(function (resolve, reject) {
      var image = new Image(); image.crossOrigin = 'anonymous';
      image.onload = function () { resolve(image); };
      image.onerror = function () { reject(new Error('تعذر تحميل الصورة.')); };
      image.src = url;
    });
  }
  function ready() {
    if (!fonts) fonts = Promise.all([
      new FontFace('SonoDesign', 'url(' + new URL('fonts/BigVesta-Bold.woff2', base) + ')', {weight:'700'}),
      new FontFace('SonoDesign', 'url(' + new URL('fonts/BigVesta-Regular.woff2', base) + ')', {weight:'400'}),
      new FontFace('SonoLatin', 'url(' + new URL('fonts/Hiragino-W6.woff2', base) + ')')
    ].map(function (f) { return f.load().then(function (loaded) { document.fonts.add(loaded); }); }));
    return fonts;
  }

  function number(value, fallback, min, max) {
    if (value === '' || value == null) return fallback;
    var n = Number(value); return Number.isFinite(n) ? Math.max(min,Math.min(max,n)) : fallback;
  }
  function family(value) { return /[\u0600-\u06ff]/.test(String(value || '')) ? 'SonoDesign, SonoLatin' : 'SonoLatin, SonoDesign'; }
  function measure(ctx, value, size, width, weight, leading) {
    var text = String(value || '').trim(); if (!text) return null;
    var fontFamily=family(text);ctx.font = weight + ' ' + size + 'px ' + fontFamily;
    var lines = [];
    text.split('\n').forEach(function(paragraph) {
      var line = '', start = lines.length;
      paragraph.split(/\s+/).forEach(function(word) {
        // Keep whole words and the chosen font size. Layout advice never blocks export.
        var candidate = line ? line+' '+word : word;
        if(line && ctx.measureText(candidate).width > width) { lines.push(line); line=word; }
        else line=candidate;
      }); lines.push(line);
      // Never leave one word alone on the last line of a multi-line title: pull a word down from the line above.
      var n=lines.length;if(n-start>=2&&line.indexOf(' ')<0&&line){var prev=lines[n-2].split(' ');if(prev.length>=3){var moved=prev.pop()+' '+line;if(ctx.measureText(moved).width<=width){lines[n-2]=prev.join(' ');lines[n-1]=moved;}}}
    });
    return {lines:lines,w:Math.max.apply(null,lines.map(function(line){return ctx.measureText(line).width;})),size:size,weight:weight,fontFamily:fontFamily,leading:leading,h:size*1.35+(lines.length-1)*size*leading};
  }
  function scenePrompt(prompt, data) {
    if(data.sceneBackground==='transparent'&&data.layoutTemplate!=='sono_before_after_cutout')return '[TRANSPARENT_CUTOUT] '+String(prompt||'')+' A single isolated subject on a fully transparent background. Preserve the requested age, identity and medical context. No text, labels or logos.';
    if(data.layoutTemplate==='sono_before_after_cutout')return '[TRANSPARENT_CUTOUT] '+String(prompt||'')+' Create an illustrative cosmetic comparison using the same adult person, AFTER on the LEFT and BEFORE on the RIGHT, aligned face and pose. A single isolated cutout with transparent background. No text, lines, labels or logos. Include shoulders and lower torso. This is an illustration, not an actual patient result.';
    if(data.brand==='dr_dina'){var age=/باركنسون|parkinson/i.test(String(prompt||''))?' Unless the brief explicitly specifies another age, show an older adult aged 55–75 with Parkinson disease, never a child.':'';return String(prompt||'')+' Portrait photograph for a neurology medical education post. Match the subject, age and condition to the scene brief. Do not assume the subject is a child. No writing, logos or borders. Keep the subject away from the small top-left logo and bottom contact strip.'+age;}
    var instructions = {
      top:'Leave the upper middle area below the logo empty with a pale plain background for a heading. Place the main subject lower in the frame.',
      bottom:'Place the main subject naturally in the upper and middle image area. Keep the lower edge pale and uncluttered for a heading below the image.',
      right:'Leave the RIGHT half empty with a pale plain background for Arabic text. Place the person and all key details on the LEFT.',
      left:'Leave the LEFT half empty with a pale plain background for Arabic text. Place the person and all key details on the RIGHT.'
    };
    if(['full_photo','full_bleed','sono_cover'].includes(data.layoutTemplate))instructions.bottom='Fill the portrait with a continuous photograph. Keep the lower third calm for a text card. Place faces and important details in the upper and middle areas.';
    return String(prompt || '')+'\nComposition: '+(instructions[data.titlePosition]||instructions.bottom)+' Extend the photograph naturally to every edge, including the top. Keep only the small upper-left corner calm and '+(data.logoVariant==='alternate'?'dark':'light')+' for a logo overlay; place faces and important details away from that corner. Do not add a blank horizontal header, white margin or separate top panel. Use a portrait frame with at least 300 additional pixels of lower body and background below the normal composition at final export scale. Do not crop at shoulders, elbows or torso. Reserve this lower extension for a gradual fade. No writing or logos.';
  }
  async function render(canvas, scene, data, options) {
    data=Object.assign({},data);
    if(data.brand==='dr_dina')return window.SSMPDDinaTemplate.render(canvas,scene,data);
    if(/^sono_before_after_/.test(data.layoutTemplate))return window.SSMPDBeforeAfterTemplate.render(canvas,scene,data);
    if(data.layoutTemplate==='sono_doctor')return window.SSMPDDoctorTemplate.render(canvas,scene,data);
    if(data.layoutTemplate==='sono_cover'&&window.SSMPDCoverTemplate)return window.SSMPDCoverTemplate.render(canvas,scene,data);
    var template=['classic','full_photo','full_bleed','split'].includes(data.layoutTemplate)?data.layoutTemplate:'classic';
    var fullBleed=template==='full_bleed',photographic=template==='full_photo'||fullBleed;
    var issues=[];
    function problem(message) {
      if(!issues.includes(message))issues.push(message);
    }
    await ready();
    if(!overlayPromise)overlayPromise=loadImage(new URL('design-templates/sono-white/overlay.png', base)).catch(function(error){overlayPromise=null;throw error;});
    var overlay = await overlayPromise,whiteFooter=null;
    if(fullBleed){if(!whiteFooterPromise)whiteFooterPromise=loadImage(new URL('design-templates/sono-white/white-footer.png',base)).catch(function(error){whiteFooterPromise=null;throw error;});whiteFooter=await whiteFooterPromise;}
    canvas.width=1080; canvas.height=1350;
    var ctx=canvas.getContext('2d');
    // مناطق العناصر على المعاينة (من الأسفل للأعلى) — بتستخدمها شاشة التصميم لفتح خيارات العنصر اللي اتضغط عليه
    var hits=[{key:'image',x:0,y:0,w:1080,h:1350},{key:'logo',x:0,y:0,w:340,h:190}];
    ctx.fillStyle='#fff'; ctx.fillRect(0,0,1080,1350);
    var side = data.titlePosition==='left' || data.titlePosition==='right';
    var sceneX = data.titlePosition==='left' ? 550 : 0;
    var sceneWidth = side ? 530 : 1080;
    if(scene) {
      var sceneTop=0,height=(fullBleed?1350:1260)-sceneTop,paddingScale=data.scenePaddingScale===2?2:data.scenePaddingScale===1?1:null,sceneZoom=number(data.zoom,1,.5,3),scale=Math.max(sceneWidth/scene.width,height/scene.height)*(paddingScale?Math.max(1/paddingScale,sceneZoom)*paddingScale:sceneZoom);
      var w=scene.width*scale,h=scene.height*scale;
      ctx.save();ctx.beginPath();ctx.rect(sceneX,sceneTop,sceneWidth,height);ctx.clip();
      ctx.drawImage(scene,sceneX+(sceneWidth-w)*number(data.x,50,0,100)/100+number(data.imageOffsetX,0,-1080,1080),sceneTop+(height-h)*number(data.y,50,0,100)/100+number(data.imageOffsetY,0,-1350,1350),w,h);ctx.restore();
    }
    var fadeStart=number(data.fadeStartY,960,500,1000),fadeEnd=number(data.fadeEndY,1105,550,1120);
    if(fadeEnd<fadeStart+50)fadeEnd=Math.min(1120,fadeStart+50);
    var fade=ctx.createLinearGradient(0,fadeStart,0,fadeEnd);
    fade.addColorStop(0,'rgba(255,255,255,0)');fade.addColorStop(1,'rgba(255,255,255,1)');
    if(!photographic){ctx.fillStyle=fade;ctx.fillRect(0,fadeStart,1080,1260-fadeStart);}
    window.SSMPDDesignPanelColor.edges(ctx,data);
    if(data.logoVariant && data.logoVariant!=='legacy') {
      if(data.logoVariant!=='cosmetics'&&(!data.logoStoragePath || data.logoBrand!=='sono' || !data.logoStoragePath.startsWith('sono/')))throw new Error('اختر نسخة لوجو سونو المحفوظة في المكتبة.');
      var logo=data.logoVariant==='cosmetics'?await loadImage(new URL('design-templates/sono-cosmetics/logo.png',base)):await logoImage(data.logoStoragePath);
      // Clip out the embedded upper logo while preserving the existing lower template and contact footer.
      if(!fullBleed){ctx.save();ctx.beginPath();ctx.rect(0,photographic?1170:200,1080,photographic?180:1150);ctx.clip();ctx.drawImage(overlay,0,0,1080,1350);ctx.restore();}
      var logoScale=Math.min(280/logo.width,125/logo.height);
      ctx.drawImage(logo,36,30,logo.width*logoScale,logo.height*logoScale);
    }else if(photographic){ctx.save();ctx.beginPath();ctx.rect(0,0,340,190);if(!fullBleed)ctx.rect(0,1170,1080,180);ctx.clip();ctx.drawImage(overlay,0,0,1080,1350);ctx.restore();}else ctx.drawImage(overlay,0,0,1080,1350);

    ctx.direction='rtl';ctx.textAlign='center';ctx.textBaseline='middle';
    var presets={bottom:{x:540,y:883,w:960},top:{x:540,y:320,w:960},right:{x:775,y:390,w:450},left:{x:305,y:390,w:450}};
    if(photographic)presets.bottom={x:540,y:845,w:930};
    var position=presets[data.titlePosition]?data.titlePosition:'bottom',p=Object.assign({},presets[position]);
    p.w=number(data.textWidth,p.w,300,1000);
    var title=measure(ctx,data.headline,number(data.headlineSize,83,20,180),p.w,700,1.12);
    var secondary=measure(ctx,data.secondaryHeadline,number(data.secondaryHeadlineSize,42,16,180),p.w,700,1.12);
    var subtitle=measure(ctx,data.subtitle,number(data.subtitleSize,42,16,100),p.w,400,1.2);
    var titleY=p.y+number(data.headlineOffset,0,-600,600);
    var subtitleY=titleY+(title?title.h/2:0)+22+(subtitle?subtitle.h/2:0)+number(data.subtitleOffset,0,-600,600);
    if(data.textOrder==='subtitle_first' && title && subtitle) {
      // Keep the same text area while reversing the two blocks, including wrapped lines.
      var stackTop=titleY-title.h/2;
      subtitleY=stackTop+subtitle.h/2+number(data.subtitleOffset,0,-600,600);
      titleY=stackTop+subtitle.h+22+title.h/2;
    }
    var secondaryY=titleY+(title?title.h/2:0)+18+(secondary?secondary.h/2:0)+number(data.secondaryHeadlineOffset,0,-600,600);if(secondary){if(data.textOrder==='subtitle_first'){secondaryY=titleY+(title?title.h/2:0)+18+secondary.h/2+number(data.secondaryHeadlineOffset,0,-600,600);}else subtitleY+=secondary.h+18;}
    var ctaSize=number(data.ctaSize,31*number(data.ctaScale,1,0.8,1.15),16,80);
    var cta=measure(ctx,data.cta,ctaSize,880,700,1.1);
    var ctaY=1088+number(data.ctaOffset,0,-900,60);
    if(cta && cta.lines.length>1) problem('نص زر التفاعل طويل. قلّل حجم الخط أو اختصره.');
    var blocks=[];
    function block(layout,y,x,width) {
      if(!layout)return;
      width=layout.w||width;
      if(x-width/2<0 || x+width/2>1080 || y-layout.h/2<0 || y+layout.h/2>1350)problem('جزء من النص خارج حدود الصورة وقد يظهر مقصوصًا.');
      if(layout.w>p.w)problem('النص أعرض من منطقة النص المختارة. يمكنك زيادة عرض المنطقة أو توزيع الكلمات على سطرين.');
      if(y-layout.h/2<190 || y+layout.h/2>1160)problem('النص قريب من اللوجو أو الفوتر. راجع شكله في المعاينة.');
      blocks.push({top:y-layout.h/2,bottom:y+layout.h/2,left:x-width/2,right:x+width/2});
    }
    block(title,titleY,p.x,p.w);block(secondary,secondaryY,p.x,p.w);block(subtitle,subtitleY,p.x,p.w);
    var buttonWidth=0,buttonHeight=0;
    if(cta) {
      ctx.font='700 '+ctaSize+'px '+cta.fontFamily;
      buttonWidth=Math.max(220,ctx.measureText(cta.lines[0]).width+70);buttonHeight=cta.h+14;
      block({h:buttonHeight},ctaY,540,buttonWidth);
    }
    for(var i=0;i<blocks.length;i++)for(var j=i+1;j<blocks.length;j++){
      var a=blocks[i],b=blocks[j];
      if(a.left<b.right && a.right>b.left && a.top<b.bottom+8 && a.bottom+8>b.top)
        problem('العناصر متداخلة. عدّل موضع السطر أو زر التفاعل.');
    }
    // Permanent rule: at least 40 px between the text above and the CTA button.
    if(cta&&blocks.length>1){var btn=blocks[blocks.length-1];blocks.slice(0,-1).forEach(function(b){if(b.bottom<=btn.top&&btn.top-b.bottom<40&&b.left<btn.right&&b.right>btn.left)problem('المسافة بين السطر التوضيحي وزر التفاعل أقل من 40 بكسل. نزّل الزر أو ارفع النص.');});}
    if(photographic&&data.panelFill!=='none'&&blocks.length){var top=Math.max(200,Math.min.apply(null,blocks.map(function(b){return b.top;}))-28),bottom=Math.min(1160,Math.max.apply(null,blocks.map(function(b){return b.bottom;}))+28);if(bottom>top){hits.push({key:'panel',x:35,y:top,w:1010,h:bottom-top});ctx.fillStyle=window.SSMPDDesignPanelColor.fill(ctx,data,{x:35,y:top,w:1010,h:bottom-top});ctx.beginPath();ctx.roundRect(35,top,1010,bottom-top,28);ctx.fill();}}
    // Opaque quiet panel under text placed over the scene; fixed overlay remains unchanged.
    [title,subtitle,secondary].forEach(function(layout,index){
      if(!layout)return;var y=index===2?secondaryY:index?subtitleY:titleY;
      if(!photographic&&position!=='bottom' && y-layout.h/2<905) {
        ctx.fillStyle='#fff';ctx.beginPath();
        ctx.roundRect(p.x-p.w/2-12,y-layout.h/2-10,p.w+24,layout.h+20,18);ctx.fill();
      }
    });
    function draw(layout,x,y,color,shadow) {
      if(!layout)return;ctx.font=layout.weight+' '+layout.size+'px '+layout.fontFamily;
      layout.lines.forEach(function(line,i){
        var baseline=y+(i-(layout.lines.length-1)/2)*layout.size*layout.leading;
        if(shadow){ctx.fillStyle='#00dedb';ctx.fillText(line,x+4,baseline+5);}
        ctx.fillStyle=color;ctx.fillText(line,x,baseline);
      });
    }
    [[title,'headline',titleY],[secondary,'secondaryHeadline',secondaryY],[subtitle,'subtitle',subtitleY]].forEach(function(t){if(t[0])hits.push({key:t[1],x:p.x-(t[0].w||p.w)/2,y:t[2]-t[0].h/2,w:t[0].w||p.w,h:t[0].h});});
    if(cta)hits.push({key:'cta',x:540-buttonWidth/2,y:ctaY-buttonHeight/2,w:buttonWidth,h:buttonHeight});
    var headlineColor=photographic?window.SSMPDDesignPanelColor.hex(data.panelTextColor,'#fff'):'#07599d';if(data.headlineFill&&data.headlineFill!=='auto'&&title)headlineColor=window.SSMPDDesignPanelColor.fill(ctx,data,{x:p.x-p.w/2,y:titleY-title.h/2,w:p.w,h:title.h},'headline');
    if(secondary){var secondaryColor=photographic?window.SSMPDDesignPanelColor.hex(data.panelTextColor,'#fff'):'#07599d';if(data.secondaryHeadlineFill&&data.secondaryHeadlineFill!=='auto')secondaryColor=window.SSMPDDesignPanelColor.fill(ctx,data,{x:p.x-p.w/2,y:secondaryY-secondary.h/2,w:p.w,h:secondary.h},'secondaryHeadline');draw(secondary,p.x,secondaryY,secondaryColor);}
    draw(title,p.x,titleY,headlineColor,!photographic&&(!data.headlineFill||data.headlineFill==='auto'));draw(subtitle,p.x,subtitleY,photographic?window.SSMPDDesignPanelColor.hex(data.panelTextColor,'#fff'):'#272727');
    if(cta){ctx.fillStyle='#ff541d';ctx.beginPath();ctx.roundRect(540-buttonWidth/2,ctaY-buttonHeight/2,buttonWidth,buttonHeight,buttonHeight/2);ctx.fill();draw(cta,540,ctaY,'#fff');}
    if(whiteFooter)ctx.drawImage(whiteFooter,0,0,1080,1350);
    canvas.designHits=hits;
    canvas.designWarnings=issues;
    canvas.designIssues=[];
    return canvas;
  }
  // سطر المصدر الطبي (data.coverSourceText) بيترسم مرة واحدة فوق أي قالب بعد ما يخلص رسمه.
  function withSource(fn){return async function(canvas,scene,data){var out=await fn.apply(this,arguments);if(data&&data.coverSourceText&&window.SSMPDDesignSource)window.SSMPDDesignSource.draw(out||canvas,data);return out;};}
  window.SSMPDDesignComposer={render:withSource(render),loadImage:loadImage,logoImage:logoImage,ready:ready,scenePrompt:scenePrompt};
})();






