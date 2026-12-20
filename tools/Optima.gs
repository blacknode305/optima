const TITLE = ["Т-207Д | УК-221ВА","Т-207К | УК-221НА","Т-225ДШ | УК-295ВБ","Т-225К | УК-295Н","Т-105/Д половинки тортов","Т-105/К половинки тортов","C173-22LB (ламинированное дно для пирогов)","Форма TABOX PRO 1500 (для пирогов)","СК-501 Контейнер","СК-231 Контейнер","СК-502К Крышка","OSQ 750 Круглый (Д/К)","Упакс 108-250 (для салата)","Упакс 108-350 (для салата)","Упакс 108 Крышка прямоугольная","К 115 (чёрные) Д/супов 500 | Банка Soul УП-Кр 500","К 115 (чёрные) Д/каши 350 | Банка Soul УП-Кр 360","Крышки К115 прозрачные | Крышка Soul УС-Кр","РКС 500 (для салата)","РКС 350 (для салата)","РК15 | УК-845Р | Кр-13(В)","РК-11М (низкая) | УК-844АР | Кр-11(Н)","РК-11Д (высокие) | УК-844Р | Кр-11(В)","РК-10 | УК-13Р","РК-19","РК-25 (высокая)","РК-35 | УК-34АР","К 258 (к/д) для куры гриль","П 186×132 прозрачные (Д/К)","ПР-КУ-СК Крафтовые прямоуг. (для блинов)","Бутылки 1 лит","Бутылки 0,3 лит","Набор №4 (Казак строй)","Тюльпаны (для булочки)","Лоток 21L","Лоток 25","Лоток 26","Лоток 28","Пищевая плёнка 38/1200","Пакеты 300/750 15 микрон","Бумага, пергамент","Перчатки одноразовые","Фартук одноразовый","Салфетки круглые","Салфетки квадрат","Б. Т.","Бумажные полотенце","Моющее средство Ника-К"];

function connectOptima() {
  const url=ScriptApp.getService().getUrl();
  if(!url) throw Error('Сначала разверните веб-приложение');
  PropertiesService.getScriptProperties().setProperty('sheetId',SpreadsheetApp.getActiveSpreadsheet().getId());
  const props=PropertiesService.getScriptProperties();
  let key=props.getProperty('secret');
  if(!key){
    key=(Utilities.getUuid()+Utilities.getUuid()).replace(/-/g,'');
    props.setProperty('secret',key);
  }
  SpreadsheetApp.getUi().alert('Только для разработчика. Скопируйте всю строку в приложение',url+'#'+key,SpreadsheetApp.getUi().ButtonSet.OK);
}
function doPost(e){
  const reply=obj=>ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(ContentService.MimeType.JSON);
  const lock=LockService.getScriptLock();
  try{
    if(e.postData.contents.length>32000)throw Error();
    const {payload,sig}=JSON.parse(e.postData.contents);
    const props=PropertiesService.getScriptProperties();
    const key=props.getProperty('secret');
    if(!key||typeof payload!=='string'||typeof sig!=='string'||sig.length!==64)throw Error();
    const expected=Utilities.computeHmacSha256Signature(payload,key,Utilities.Charset.UTF_8).map(b=>(b&255).toString(16).padStart(2,'0')).join('');
    let diff=0;
    for(let i=0;i<64;i++)diff|=expected.charCodeAt(i)^sig.charCodeAt(i);
    if(diff)throw Error();
    const {time,rows}=JSON.parse(payload);
    if(!Number.isSafeInteger(time)||Math.abs(time-Date.now())>300000||!rows||typeof rows!=='object'||Array.isArray(rows))throw Error();
    const entries=Object.entries(rows);
    if(!entries.length||entries.length>48)throw Error();
    lock.waitLock(5000);
    if(time<=Number(props.getProperty('last')||0))throw Error();
    const sheet=SpreadsheetApp.openById(props.getProperty("sheetId")).getSheetByName('Лободы');
    if(sheet.getSheetId()!==580411057||sheet.getRange('D2').getValue()!=='Остаток')throw Error();
    const labels=sheet.getRange('A3:B50').getValues();
    const range=sheet.getRange('D3:D50');
    const values=range.getValues();
    if(range.getFormulas().some(r=>r[0])||values.some(r=>String(r[0]).startsWith('=')))throw Error();
    for(const [k,v] of entries){
      const i=Number(k)-1;
      if(!Number.isInteger(i)||i<0||i>=48||String(i+1)!==k||Number(labels[i][0])!==i+1||labels[i][1]!==TITLE[i])throw Error();
      if(typeof v!=='string'||v.length>480||/[\r\n]/.test(v))throw Error();
      const parts=v.split(' | ');
      if(parts.length!==TITLE[i].split('|').length ||
         !parts.some(part=>/^\d/.test(part)) ||
         parts.some(part=>part.includes('|') || (part!=='—' && !/^\d/.test(part))))throw Error();
      values[i][0]=v;
    }
    range.setValues(values);
    SpreadsheetApp.flush();
    props.setProperty('last',String(time));
    return reply({ok:true,count:entries.length});
  }catch(err){return reply({ok:false});}
  finally{if(lock.hasLock())lock.releaseLock();}
}
