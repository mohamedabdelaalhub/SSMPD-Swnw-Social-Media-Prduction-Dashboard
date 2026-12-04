'use strict';
self.window=self;
importScripts('parser.js?v=h-e215c0e90e3b','parser-status.js?v=h-33a47e021bae','parser-meta.js?v=h-bc2745491bc7','parser-auto.js?v=h-ebbda1ad6d34','schedule.js?v=h-142a564568c7','analytics.js?v=h-f8210e90d1a6','reports.js?v=h-746578a156f1','data-integrity.js?v=h-2273a351c3e1','privacy.js?v=h-2a74f6691ce5','insights.js?v=h-2cfd6ffc9f00','rules.js?v=h-69c02bcf9556','compute-logic.js?v=h-a435fe4b838e');
self.onmessage=function(e){
  const {id,task,payload}=e.data;
  try{
    if((task==='workbook'||task==='parseReport')&&!self.XLSX)importScripts('https://cdnjs.cloudflare.com/ajax/libs/xlsx/0.18.5/xlsx.full.min.js');
    self.postMessage({id,result:self.SonoComputeLogic.execute(task,payload)});
  }catch(error){self.postMessage({id,error:error.message||String(error)});}
};

