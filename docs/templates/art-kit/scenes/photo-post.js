// real photo treatment (Swnw). Run with PHOTO=<absolute path of the downloaded picture>; set fx,fy to the centre of the subject
const L=require('../layout.js');
module.exports=out=>L.photo({brand:'swnw',file:process.env.PHOTO,fx:.5,fy:.55,tx:.56,ty:.36,zoom:1.04,tag:'صحة القلب',title:'القهوة<br>بترفع <i>ضغطك</i>؟',sub:'كام فنجان في اليوم يبقى آمن؟',cta:'احجز موعدك',src:'NHS',out});
