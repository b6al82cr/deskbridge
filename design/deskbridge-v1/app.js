'use strict';
const $ = (s, root = document) => root.querySelector(s);
const $$ = (s, root = document) => [...root.querySelectorAll(s)];
const app = $('#app'), main = $('#main'), session = $('#session'), dialog = $('#dialog');
const deviceData = [
  { key:'studio', name:'工作室电脑', os:'Windows 11', id:'482 761 309', tag:'win', online:true, wallpaper:'device-sample-img29.webp' },
  { key:'mac', name:'MacBook Air', os:'macOS', id:'391 624 087', tag:'mac', online:true, wallpaper:'device-sample-img30.webp' },
  { key:'home-pc', name:'家用电脑', os:'Windows 11', id:'615 284 760', tag:'win', online:false },
  { key:'mac-mini', name:'Mac mini', os:'macOS', id:'527 193 624', tag:'mac', online:false },
];
const wallpapers={base:'原有壁纸',pc1:'雪山暮色',pc2:'林间远景',pc3:'夜湖雪峰',phone1:'山谷晨光',phone2:'群山余晖',phone3:'雪峰倒影'};
const wallpaperKeys=Object.keys(wallpapers).slice(1);
const wallpaperPath=(id,thumb=false)=>id==='base'?'./wallpaper.svg':`./wallpapers/${id}${thumb?'-thumb':''}.webp`;
const escapeHtml=value=>String(value).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'})[c]);
const isPreset=id=>wallpaperKeys.includes(id);
const isCustomImage=value=>typeof value==='string'&&value.length<600000&&/^data:image\/(?:webp|png|jpeg);base64,[\w+/]+=*$/.test(value);
const navData = [
  { key:'connect', label:'连接', icon:'home' },
  { key:'devices', label:'我的设备', compact:'设备', icon:'grid' },
  { key:'settings', label:'设置', icon:'settings' },
];
const state = {
  page:'connect', id:'', active:null, pending:null, theme:'light', opacity:56, keyboard:'26', keysTab:'ime', shift:false, symbols:false, group:null, desktopShown:false, defaultMode:'touch', mode:'touch', scale:'fit',
  noteOpen:false, dockOpen:false, audio:true, virtualMouse:true, mousePosition:null, remoteMenu:false, cursor:{x:64,y:51}, tool:null,
  wallpapers:{wide:'pc1',phone:'base'}, devicePrefs:{}, settingsSection:'appearance', settingsDetail:false,
  defaults:{scale:'fit',quality:'balanced',viewOnly:false,showCursor:true,qualityMonitor:false,audio:true,clipboardSync:true},
  morePage:'main', moreScroll:0, moreBack:null, viewOnly:false, locked:false, quality:'balanced', qualityMonitor:false, showCursor:true, swapMouse:false, clipboardSync:true,
  history:[{device:deviceData[0], time:'昨天 21:32', caption:'密码验证 · 18 分钟', key:'fixture1'},
           {device:deviceData[1], time:'11 月 29 日', caption:'密码验证 · 9 分钟', key:'fixture2'}],
};
let toastTimer, phaseTimer, connectFrom;
const icon = id => `<svg class="icon" aria-hidden="true"><use href="#${id}"/></svg>`;
const heading = (title,sub) => `<div class="page-head"><div><h1 tabindex="-1">${title}</h1><p>${sub}</p></div></div>`;
const platformMark = device => icon(device.tag==='mac'?'apple-mark':'windows-mark');
const badge = device => `<span class="device-art ${device.tag}">${platformMark(device)}</span>`;
const getDevice = key => deviceData.find(d => d.key === key);
const deviceName = device => escapeHtml(state.devicePrefs[device.key]?.alias || device.name);
const wallSlot = () => $('#showcase').dataset.view==='phone'?'phone':'wide';
const formatID = str => str.replace(/\D/g,'').slice(0,9).replace(/(\d{3})(?=\d)/g,'$1 ');
const button = (label, action, type='secondary-btn', glyph='') => `<button type="button" class="${type}" data-action="${action}">${glyph ? icon(glyph) : ''}${label}</button>`;
const textAction = (label, page) => `<button type="button" class="text-btn" data-page="${page}">${label}${icon('chev')}</button>`;
function nav(root, compact) {
  root.innerHTML = navData.map(item => `<button type="button" data-page="${item.key}" ${(state.page===item.key || state.page==='history' && item.key==='connect')?'aria-current="page"':''}>${icon(item.icon)}<span>${compact && item.compact || item.label}</span></button>`).join('');
}
function renderDeviceCover(device, showWallpaper=true, interactive=false) {
  const original=device.wallpaper?`./${device.wallpaper}`:'';
  const custom=state.devicePrefs[device.key]?.wallpaper;
  const src=showWallpaper ? (isPreset(custom)?wallpaperPath(custom):isCustomImage(custom)?custom:original) : '';
  const fallback=src&&original&&original!==src?` data-fallback="${original}"`:'';
  const artwork=`<span class="device-cover-mark">${platformMark(device)}</span>${src?`<img src="${src}" alt="" decoding="async"${fallback}>`:''}`;
  if(interactive)return `<button type="button" class="device-cover ${device.tag}" data-device-wall="${device.key}" aria-label="更换${deviceName(device)}的卡片壁纸" title="更换卡片壁纸">${artwork}</button>`;
  return `<div class="device-cover ${device.tag}" aria-hidden="true">${artwork}</div>`;
}
function renderDeviceIdentity(device, detail) {
  return `<div class="device-identity">${renderDeviceCover(device,false)}<div class="history-name"><strong>${deviceName(device)}</strong><small>${detail}</small></div></div>`;
}
function renderDeviceCard(device) {
  return `<article class="device-card ${device.online?'':'device-offline'}" data-device="${device.key}">
    ${renderDeviceCover(device,true,true)}
    <div class="device-info"><div class="device-title"><strong title="${deviceName(device)}">${deviceName(device)}</strong><button type="button" class="device-rename" data-device-name="${device.key}" aria-label="修改${deviceName(device)}的备注名" title="修改备注名">${icon('edit')}</button></div><span class="device-platform">${badge(device)}${device.os}</span></div>
    ${device.online?`<div class="device-actions"><button type="button" class="device-transfer" data-transfer="${device.key}" aria-label="向${deviceName(device)}传输文件" title="文件传输">${icon('transfer')}<span>文件传输</span></button><button type="button" class="subtle-btn glass-connect" data-connect="${device.key}" aria-label="连接${deviceName(device)}">连接</button></div>`:''}
  </article>`;
}
function renderDevices() {
  return [true,false].map(online=>{
    const devices=deviceData.filter(device=>device.online===online);
    return `<details class="device-group" data-presence="${online?'online':'offline'}" open><summary>${online?'在线设备':'离线设备'} <span>${devices.length}</span>${icon('down')}</summary><div class="devices">${devices.map(renderDeviceCard).join('')}</div></details>`;
  }).join('');
}
function renderHistory(limit) {
  return `<ul class="list-frame">${state.history.slice(0,limit).map(({device,time,caption})=>`<li class="history-row">${renderDeviceIdentity(device,caption)}<time class="history-time">${time}</time><button type="button" class="history-retry" data-connect="${device.key}" aria-label="重新连接${deviceName(device)}" title="重新连接">${icon('arrow')}</button></li>`).join('')}</ul>`;
}
function renderHome() {
  return heading('远程连接','输入设备 ID，或从下方设备发起连接。') + `
  <section class="hero" aria-labelledby="quick-title">
    <div class="hero-content"><h2 id="quick-title">设备 ID</h2>
      <form class="connect-form" id="connect-form" novalidate><label class="id-field" for="device-id" aria-label="远程设备 ID">${icon('keypad')}<input id="device-id" name="device-id" aria-label="远程设备 ID" aria-describedby="id-hint id-error" inputmode="numeric" autocomplete="off" maxlength="16" placeholder="例如 482 761 309"></label>
      <button class="primary-btn glass-connect" type="submit">连接</button></form>
      <div class="demo-line" id="id-hint"><span>没有设备 ID？</span><button type="button" class="demo-link" data-action="fill-id">填入示例 ID</button></div>
      <span class="form-error" id="id-error" role="alert" hidden></span>
    </div>
  </section>
  <section class="section home-devices" aria-label="我的设备">${renderDevices()}</section>
  <section class="section home-history" aria-labelledby="history-title"><div class="section-head"><h2 id="history-title">最近连接</h2>${textAction('全部记录','history')}</div>${renderHistory(2)}</section>`;
}
const wallButtons=(ids,current,attr,thumb=true)=>ids.map(id=>`<button type="button" class="wall-choice" data-${attr}="${id}" aria-pressed="${id===current}"><img src="${wallpaperPath(id,thumb)}" alt="" decoding="async"><span>${wallpapers[id]}</span></button>`).join('');
const settingsSections={
  appearance:{label:'外观',description:'主题、透明度、应用壁纸',icon:'picture'},
  general:{label:'常规',description:'控制方式、键盘、声音',icon:'settings'},
  display:{label:'显示与画质',description:'画面比例、画质和观看模式',icon:'monitor'},
  security:{label:'安全与权限',description:'会话剪贴板、身份验证',icon:'shield'},
  network:{label:'网络',description:'中继、代理和连接方式',icon:'signal'},
  account:{label:'账户与设备',description:'已保存设备、账户状态',icon:'person'},
  about:{label:'关于',description:'版本和演示范围',icon:'info'},
};
const settingScale=[['fit','适合屏幕'],['zoom','放大画面']];
const settingQuality=[['smooth','流畅'],['balanced','均衡'],['sharp','清晰']];
const settingMode=[['touch','屏幕触控'],['trackpad','鼠标指针']];
const prefOptions={scale:settingScale,quality:settingQuality,keyboard:[['26','26 键'],['9','九键']],defaultMode:settingMode};
const settingsCategory=key=>settingsSections[key]?.label;
const prefValue=key=>key==='defaultMode'||key==='keyboard'?state[key]:state.defaults[key];
const prefLabel=(label,note='')=>`${label}${note?`<small>${note}</small>`:''}`;
const prefRow=(label,control,note='')=>`<div class="pref-row"><span>${prefLabel(label,note)}</span>${control}</div>`;
const prefGroup=(label,body,extra='')=>`<section class="pref-group"><header class="pref-group-head"><h3>${label}</h3>${extra}</header><div class="setting-box pref-card">${body}</div></section>`;
const prefSelect=(key,label,note)=>`<div class="pref-row"><label for="pref-${key}">${prefLabel(label,note)}</label><select id="pref-${key}" data-pref-select="${key}">${prefOptions[key].map(([value,text])=>`<option value="${value}" ${prefValue(key)===value?'selected':''}>${text}</option>`).join('')}</select></div>`;
const prefSwitch=(key,label,note='')=>`<button class="pref-row pref-switch" type="button" role="switch" aria-checked="${prefValue(key)}" data-pref-switch="${key}"><span>${prefLabel(label,note)}</span><i aria-hidden="true"></i></button>`;
const prefNative=(label,note='')=>prefRow(label,'<span class="pref-meta">客户端接入后可用</span>',note);
function renderWallSettings(){
  const slot=wallSlot(), current=state.wallpapers[slot];
  return `<div class="wall-settings pref-wall">${prefGroup('应用壁纸',`<div class="wall-grid" role="group" aria-labelledby="pref-wide-wall"><h4 id="pref-wide-wall">横图</h4>${wallButtons(wallpaperKeys.slice(0,3),current,'app-wall',false)}</div>
      <div class="wall-grid portrait-walls" role="group" aria-labelledby="pref-phone-wall"><h4 id="pref-phone-wall">竖图</h4>${wallButtons(wallpaperKeys.slice(3),current,'app-wall',false)}</div>`,
    `<button type="button" class="pref-reset" data-app-wall="base" aria-pressed="${current==='base'}">${current==='base'?'原有壁纸已启用':'恢复原有壁纸'}</button>`)}
    <p class="pref-foot">当前调整：${slot==='phone'?'手机竖屏':'桌面与手机横屏'}。两套壁纸分别保存。</p></div>`;
}
function renderSettingsContent(key){
  switch(key){
    case 'appearance':
      return prefGroup('主题与材质',`<div class="theme-gallery" role="group" aria-label="主题">${[['light','浅色'],['dark','深色'],['ivory','米白色']].map(([value,label])=>`<button type="button" class="theme-tile" data-theme-choice="${value}" aria-pressed="${state.theme===value}"><span class="theme-swatch" aria-hidden="true"><i></i><i></i></span><span>${label}${icon('check')}</span></button>`).join('')}</div>
        <div class="pref-row pref-opacity"><label for="panel-opacity">${prefLabel('面板透明度','0% 磨砂 · 100% 清透')}</label><div class="opacity-control"><input id="panel-opacity" type="range" min="0" max="100" step="1" value="${state.opacity}" style="--fill:${state.opacity}%"><output id="panel-value" for="panel-opacity">${state.opacity}%</output></div></div>`)+renderWallSettings();
    case 'general':
      return prefGroup('输入与音频',prefSelect('defaultMode','默认控制方式')+prefSelect('keyboard','虚拟键盘布局')+prefSwitch('audio','连接时开启声音','会话内仍可随时静音'))+
        `<p class="pref-foot">默认值用于下一次演示连接。</p>`+prefGroup('客户端功能',prefNative('语言与硬件编解码','系统语言与设备能力')+prefNative('会话录屏与远程打印'));
    case 'display':
      return prefGroup('画面',prefSelect('scale','默认画面比例')+prefSelect('quality','默认画质预设','模拟会话会显示所选预设'))+
        prefGroup('观看与指针',prefSwitch('viewOnly','默认仅观看','连接后暂停鼠标和键盘输入')+prefSwitch('showCursor','显示远程指针')+prefSwitch('qualityMonitor','显示质量监测'))+
        `<p class="pref-foot">默认值用于下一次演示连接。</p>`;
    case 'security':
      return prefGroup('演示会话',prefSwitch('clipboardSync','允许会话剪贴板','仅控制演示记事本内的复制与粘贴'))+
        prefGroup('身份验证与访问控制',prefNative('连接验证','一次性密码、固定密码或对端确认')+prefNative('设备权限','文件传输、音频和远程输入授权')+prefNative('双重验证'));
    case 'network':
      return prefGroup('连接服务',prefNative('ID 与中继服务器')+prefNative('SOCKS5 / HTTP(S) 代理')+prefNative('WebSocket 与 UDP'))+
        `<p class="pref-foot">原型使用本地示例设备，未配置服务器或代理。</p>`;
    case 'account':
      return prefGroup('设备与账户',`<button class="pref-row pref-link" type="button" data-page="devices"><span>${prefLabel('我的设备','查看设备、编辑备注名和封面')}</span>${icon('chev')}</button>`+prefNative('账户登录与同步'));
    case 'about':
      return prefGroup('DeskBridge',prefRow('交互原型','<span class="pref-meta">V8</span>')+prefRow('会话类型','<span class="pref-meta">本地演示</span>')+prefRow('支持的演示布局','<span class="pref-meta">桌面、手机竖屏和横屏</span>'));
  }
}
function renderSettings(){
  const key=state.settingsSection, section=settingsSections[key];
  const categoryList=Object.entries(settingsSections).map(([value,item])=>`<button type="button" class="pref-nav-row" data-setting-section="${value}" ${key===value?'aria-current="page"':''}><i class="pref-symbol">${icon(item.icon)}</i><span>${item.label}<small>${item.description}</small></span>${icon('chev')}</button>`).join('');
  return `<div class="pref-screen ${state.settingsDetail?'pref-open':''}">${heading('设置','')}
    <div class="pref-shell"><nav class="pref-nav" aria-label="设置分类">${categoryList}</nav>
    <section class="pref-detail" aria-labelledby="pref-title"><header class="pref-head"><button class="pref-back" type="button" data-action="settings-back" aria-label="返回设置目录">${icon('back')}设置</button><i class="pref-symbol">${icon(section.icon)}</i><h2 id="pref-title" tabindex="-1">${section.label}</h2></header><div class="pref-content">${renderSettingsContent(key)}</div></section></div></div>`;
}
function showSettingsSection(key,detail=true){
  if(!settingsCategory(key))return;
  Object.assign(state,{settingsSection:key,settingsDetail:detail});
  const screen=$('.pref-screen',main);
  if(!screen){state.page='settings';renderPage(true);$('#pref-title',main).focus({preventScroll:true});return;}
  screen.outerHTML=renderSettings();
  const target=detail?$('#pref-title',main):$(`[data-setting-section="${key}"]`,main);
  target.focus({preventScroll:true});
  target.scrollIntoView({block:'nearest'});
}
function renderPage(shouldFocus=false) {
  closeDeviceMenu();
  const page = navData.find(item => item.key === state.page) || {label:'连接记录'};
  $('#crumb').textContent = page.label;
  nav($('#side-nav'), false);
  nav($('#bottom-nav'), true);
  switch (state.page) {
    case 'devices': main.innerHTML = heading('我的设备','从已保存的设备发起连接。') + renderDevices(); break;
    case 'history': main.innerHTML = heading('连接记录','再次连接用过的电脑。') + '<button type="button" class="text-btn" data-page="connect">返回连接</button>' + renderHistory(12); break;
    case 'settings': main.innerHTML = renderSettings(); break;
    default:
      main.innerHTML = renderHome();
      $('#device-id').value = state.id;
  }
  if(shouldFocus) $('h1', main).focus({preventScroll:true});
}
function toast(message) {
  clearTimeout(toastTimer); $('#toast').textContent = message;
  toastTimer = setTimeout(()=> $('#toast').textContent='', 2600);
}
function resetToast(){ clearTimeout(toastTimer); $('#toast').textContent=''; }
function showDialog(title, copy, content, actions, kind='general') {
  if (dialog.open) dialog.close();
  dialog.dataset.kind=kind;
  dialog.innerHTML=`<div class="dialog-top">${kind==='auth'||kind==='connecting'?`<span class="dialog-emblem">${icon(kind==='auth'?'lock':'signal')}</span>`:kind==='transfer'?`<span class="dialog-emblem">${icon('transfer')}</span>`:''}<h2 id="dialog-title">${title}</h2><button type="button" class="icon-soft" data-action="cancel-dialog" aria-label="关闭提示">${icon('close')}</button></div><p>${copy}</p>${content}<div class="dialog-actions">${actions}</div>`;
  dialog.showModal();
}
const deviceMenu=$('#device-menu');
let menuTrigger=null, menuAnchor=null;
function closeDeviceMenu(restore=false){
  if(deviceMenu.hidden)return;
  deviceMenu.hidden=true;
  if(restore)menuTrigger?.focus({preventScroll:true});
  menuTrigger=null;menuAnchor=null;
}
function openDeviceMenu(device,card,x,y){
  menuTrigger=$('[data-device-wall]',card);menuAnchor=menuTrigger.getBoundingClientRect();
  deviceMenu.innerHTML=`<strong>${deviceName(device)}</strong><button type="button" data-device-name="${device.key}">${icon('edit')}更改备注名</button><button type="button" data-device-wall="${device.key}">${icon('picture')}更换卡片壁纸</button>${state.devicePrefs[device.key]?.wallpaper?`<button type="button" data-device-reset="${device.key}">${icon('refresh')}恢复自动壁纸</button>`:''}`;
  deviceMenu.hidden=false;
  deviceMenu.style.left=`${Math.max(6,Math.min(x,innerWidth-deviceMenu.offsetWidth-6))}px`;
  deviceMenu.style.top=`${Math.max(6,Math.min(y,innerHeight-deviceMenu.offsetHeight-6))}px`;
  $('button',deviceMenu).focus({preventScroll:true});
}
function writeDevicePref(device,patch){
  const updated={...state.devicePrefs,[device.key]:{...state.devicePrefs[device.key],...patch}};
  try{localStorage.setItem('deskbridge-device-preferences',JSON.stringify(updated));}catch{return false;}
  state.devicePrefs=updated;
  return true;
}
function refreshDeviceCard(device,focusType){
  const card=$(`[data-device="${device.key}"]`,main);
  if(card)card.outerHTML=renderDeviceCard(device);
  $$('.history-row',main).forEach(row=>{
    const retry=$(`[data-connect="${device.key}"]`,row);
    if(!retry)return;
    $('.device-identity',row).outerHTML=renderDeviceIdentity(device,escapeHtml($('.history-name small',row).textContent));
    retry.setAttribute('aria-label',`重新连接${state.devicePrefs[device.key]?.alias||device.name}`);
  });
  if(focusType)$(`.device-card [data-device-${focusType}="${device.key}"]`,main)?.focus({preventScroll:true});
}
function prefError(message){const error=$('#device-pref-error',dialog);error.textContent=message;error.hidden=false;}
function finishDevicePreference(device,patch,field){
  if(!writeDevicePref(device,patch)){prefError('浏览器无法保存此更改，请检查可用存储空间。');return;}
  dialog.close('saved');refreshDeviceCard(device,field);
}
function openDeviceName(device){
  closeDeviceMenu();
  connectFrom=$(`.device-card [data-device-name="${device.key}"]`,main);
  showDialog('更改备注名','留空则显示设备原名。',`<form id="device-name-form" data-device-key="${device.key}"><label for="device-alias">设备备注名</label><input id="device-alias" type="text" value="${escapeHtml(state.devicePrefs[device.key]?.alias||'')}" placeholder="${escapeHtml(device.name)}" maxlength="28" autocomplete="off"><span id="device-pref-error" class="form-error" role="alert" hidden></span></form>`,button('取消','cancel-dialog')+`<button class="primary-btn glass-connect" type="submit" form="device-name-form">保存</button>`);
  const field=$('#device-alias',dialog);field.focus({preventScroll:true});field.select();
}
function openDeviceWallpaper(device){
  closeDeviceMenu();
  connectFrom=$(`.device-card [data-device-wall="${device.key}"]`,main);
  const current=state.devicePrefs[device.key]?.wallpaper;
  showDialog('卡片壁纸',deviceName(device),`<div class="card-wall-editor" data-device-key="${device.key}">
    <div class="card-wall-preview">${renderDeviceCover(device)}</div><div class="card-wall-actions"><button type="button" class="secondary-btn" data-device-reset="${device.key}">恢复自动壁纸</button><label class="secondary-btn wall-file">导入图片<input type="file" id="wall-file" accept="image/png,image/jpeg,image/webp" aria-label="导入卡片图片"></label></div>
    <small class="card-wall-help">优先使用自选图片。恢复自动后，先用设备壁纸，读不到再用系统图标。</small>
    <div class="wall-grid" role="group" aria-label="卡片壁纸预设">${wallButtons(wallpaperKeys,current,'card-wall')}</div>
    <span id="device-pref-error" class="form-error" role="alert" hidden></span></div>`,button('完成','cancel-dialog'));
}
async function importCardWallpaper(input){
  const file=input.files[0], editor=input.closest('.card-wall-editor');
  if(!file)return;
  if(!['image/png','image/jpeg','image/webp'].includes(file.type)||file.size>20*1024*1024){prefError('请选择不超过 20 MB 的 PNG、JPEG 或 WebP 图片。');input.value='';return;}
  editor.inert=true;
  let image, data;
  try{
    image=await createImageBitmap(file);
    const scale=Math.min(1,960/Math.max(image.width,image.height));
    const canvas=document.createElement('canvas');
    canvas.width=Math.max(1,Math.round(image.width*scale));canvas.height=Math.max(1,Math.round(image.height*scale));
    canvas.getContext('2d').drawImage(image,0,0,canvas.width,canvas.height);
    data=canvas.toDataURL('image/webp',.82);
    if(!isCustomImage(data))throw Error('Invalid image');
  }catch{
    if(editor.isConnected&&dialog.open)prefError('无法读取这张图片，请换一张再试。');
  }finally{image?.close();editor.inert=false;input.value='';}
  if(data&&isCustomImage(data)&&editor.isConnected&&dialog.open)finishDevicePreference(getDevice(editor.dataset.deviceKey),{wallpaper:data},'wall');
}
function applyAppWallpaper(){
  const id=state.wallpapers[wallSlot()];
  app.dataset.wallpaper=id;
  app.style.setProperty('--scene-photo',`url("${wallpaperPath(id)}")`);
  app.dataset.demoWallpaper=wallSlot()==='wide'&&id!=='base'?'photo':'illustration';
  $$('[data-app-wall]',main).forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.appWall===id)));
}
function showAuth(device, opener) {
  connectFrom = opener;
  if(!device.online){toast('设备已离线，暂时无法连接');return;}
  state.pending=device;
  showDialog('身份验证','连接到此设备前需验证密码或由对端确认。',`<div class="dialog-device connection-device">${renderDeviceIdentity(device,`${device.os} · ${device.id}`)}</div>`,button('取消','cancel-dialog')+button('继续演示','start-session','primary-btn glass-connect'),'auth');
  $('[data-action="start-session"]',dialog).focus();
}
function runConnection() {
  const device = state.pending;
  if (!device) return;
  showDialog('正在连接','正在打开示例远程桌面…',`<div class="dialog-device connection-device">${renderDeviceIdentity(device,`${device.os} · ${device.id}`)}</div>`,button('取消','cancel-dialog'),'connecting');
  clearTimeout(phaseTimer);
  phaseTimer = setTimeout(()=>{
    dialog.close('connected');
    Object.assign(state,state.defaults,{active:device,pending:null,tool:null,mode:state.defaultMode,noteText:'',demoClipboard:'',noteOpen:true,desktopShown:false,dockOpen:false,mousePosition:null,remoteMenu:false,morePage:'main',moreScroll:0,moreBack:null,locked:false,swapMouse:false,keysTab:'ime',shift:false,symbols:false,group:null,cursor:{x:63,y:49}});
    resetToast();
    renderSession();
    app.scrollIntoView({block:'nearest'});
    $('#session-title').focus({preventScroll:true});
  },500);
}
const maxTransferBytes=24*1024*1024;
let transfer=null;
const transferSize=bytes=>bytes<1024?`${bytes} B`:bytes<1024*1024?`${(bytes/1024).toFixed(1)} KB`:`${(bytes/(1024*1024)).toFixed(1)} MB`;
function openTransfer(device,opener){
  if(!device.online)return;
  closeDeviceMenu();connectFrom=opener;
  transfer={files:[],sent:0,total:0,status:'idle',reader:null};
  showDialog('文件传输','本地演示：文件只在此浏览器读取，不会发往远程设备。',`<div class="dialog-device connection-device">${renderDeviceIdentity(device,`${device.os} · ${device.id}`)}</div>
    <div class="transfer-picker">${icon('file')}<span><strong>选择要发送的文件</strong><small>可多选，总计不超过 24 MB</small></span><label class="secondary-btn wall-file">选择文件<input id="transfer-files" type="file" multiple aria-label="选择文件"></label></div>
    <ul id="transfer-list" class="transfer-list" aria-label="待发送文件" hidden></ul>
    <div id="transfer-progress" class="transfer-progress" hidden><progress max="100" value="0" aria-label="模拟传输进度"></progress><span id="transfer-percent">0%</span></div>
    <div id="transfer-status" class="transfer-status" role="status" hidden></div>`,button('关闭','cancel-dialog')+`<button type="button" class="secondary-btn" data-action="stop-transfer" hidden>取消传输</button><button type="button" class="primary-btn glass-connect" data-action="start-transfer" disabled>开始传输</button>`,'transfer');
}
function setTransferStatus(text){
  const status=$('#transfer-status',dialog);status.textContent=text;status.hidden=!text;
}
function paintTransferProgress(){
  const value=transfer.total?Math.min(100,Math.round(100*transfer.sent/transfer.total)):0;
  $('progress',dialog).value=value;$('#transfer-percent',dialog).textContent=`${value}%`;
}
function prepareTransfer(input){
  if(!transfer||transfer.status==='working')return;
  const files=Array.from(input.files);
  if(!files.length)return;
  const total=files.reduce((sum,file)=>sum+file.size,0);
  const allowed=total<=maxTransferBytes&&files.length<=20;
  Object.assign(transfer,{files:allowed?files:[],total:allowed?total:0,sent:0,status:'idle'});
  $('#transfer-progress',dialog).hidden=true;
  const list=$('#transfer-list',dialog);
  list.innerHTML=transfer.files.map(file=>`<li><strong>${escapeHtml(file.name)}</strong><small>${transferSize(file.size)}</small></li>`).join('');list.hidden=!allowed;
  $('[data-action="start-transfer"]',dialog).disabled=!allowed;
  setTransferStatus(allowed?'':'一次最多选择 20 个文件，总计不超过 24 MB。');
  input.value='';
}
function finishTransfer(job,status,text){
  if(transfer!==job||job.status!=='working')return;
  job.status=status;job.reader=null;
  if(status==='done'){$('progress',dialog).value=100;$('#transfer-percent',dialog).textContent='100%';}
  $('#transfer-files',dialog).disabled=false;
  const stop=$('[data-action="stop-transfer"]',dialog), start=$('[data-action="start-transfer"]',dialog);
  start.disabled=false;
  if(document.activeElement===stop)start.focus();
  stop.hidden=true;
  setTransferStatus(text);
}
function startTransfer(){
  const job=transfer;
  if(!job||!job.files.length||job.status==='working')return;
  job.status='working';job.sent=0;
  $('#transfer-files',dialog).disabled=true;
  const stop=$('[data-action="stop-transfer"]',dialog);
  stop.hidden=false;stop.focus();
  $('[data-action="start-transfer"]',dialog).disabled=true;
  $('#transfer-progress',dialog).hidden=false;paintTransferProgress();setTransferStatus('正在模拟传输…');
  let index=0,offset=0;
  function next(){
    if(transfer!==job||job.status!=='working')return;
    if(index>=job.files.length){finishTransfer(job,'done',`演示完成 · ${job.files.length} 个文件。未发送到远程设备。`);return;}
    const file=job.files[index], end=Math.min(file.size,offset+262144);
    if(end===offset){index++;offset=0;job.timer=setTimeout(next,70);return;}
    const reader=new FileReader();job.reader=reader;
    reader.onload=()=>{
      if(transfer!==job||job.status!=='working')return;
      job.reader=null;job.sent+=end-offset;offset=end;paintTransferProgress();
      if(offset===file.size){index++;offset=0;}
      job.timer=setTimeout(next,70);
    };
    reader.onerror=()=>finishTransfer(job,'failed','无法读取文件，请重新选择。');
    reader.readAsArrayBuffer(file.slice(offset,end));
  }
  job.timer=setTimeout(next,260);
}
function stopTransfer(close=false){
  const job=transfer;if(!job)return;
  clearTimeout(job.timer);job.reader?.abort();
  if(close)transfer=null;
  else finishTransfer(job,'cancelled','已取消本次演示，可以重新开始。');
}
const showcase=$('#showcase');
const inLandscape=()=>showcase.dataset.view==='landscape';
const inPhone=()=>showcase.dataset.view!=='desktop';
const toolInfo = [
  {key:'keyboard',label:'键盘',icon:'keyboard'}, {key:'more',label:'更多',icon:'dots'},
];
function renderSession() {
  const device=state.active;
  if (!device) return;
  app.classList.add('session-open');
  session.hidden=false;
  session.innerHTML = `<header class="session-head">${badge(device)}<div class="session-name"><strong id="session-title" tabindex="-1">${deviceName(device)}</strong><small><i class="signal-dot"></i>演示会话 · ${device.tag==='mac'?'macOS':'Windows'}<span id="view-only-badge" hidden>仅观看</span></small></div>${button('断开','ask-disconnect','disconnect-btn','close')}<button type="button" class="dock-toggle" data-action="toggle-dock" aria-label="显示 Dock" aria-controls="maybe-tool" aria-expanded="false">${icon('dock-toggle')}</button></header>
  <div class="session-stage"><div class="remote-display ${device.tag==='mac'?'mac-wall':''}" id="remote-display" aria-label="模拟远程桌面"><div class="wallpaper"></div><span class="remote-badge">${icon('signal').replace('class="icon"','class="icon" style="width:12px;height:12px"')} 示例桌面</span><div class="demo-dock"><button type="button" data-action="demo-note" aria-label="打开示例记事本" title="打开示例记事本">${icon('note')}</button></div><div class="mock-note" id="mock-note" ${state.noteOpen?'':'hidden'}><div class="mock-note-head"><span>示例记事本</span><button type="button" data-action="demo-close-note" aria-label="关闭示例记事本">${icon('close')}</button></div><textarea id="remote-note" aria-label="示例记事本文字" spellcheck="false"></textarea></div><div class="remote-cursor" aria-hidden="true" id="remote-cursor">${icon('cursor')}</div><div class="remote-context" id="remote-context" hidden><button type="button" data-action="demo-note">打开记事本</button></div><div id="demo-quality" class="demo-quality" hidden></div><div id="demo-lock" class="demo-lock" hidden>${icon('lock')}<strong>示例桌面已锁定</strong><button type="button" data-action="unlock-demo">解锁演示</button></div></div>
  <div class="virtual-mouse" id="virtual-mouse" role="group" aria-label="虚拟鼠标" hidden>
    <button type="button" data-mouse-click="left" aria-label="鼠标左键" title="鼠标左键"><span>左键</span></button>
    <button type="button" data-mouse-click="right" aria-label="鼠标右键" title="鼠标右键"><span>右键</span></button>
    <div class="mouse-grip" title="拖动移动指针"><span class="mouse-grip-bars" aria-hidden="true"><i></i><i></i></span><span>拖动鼠标</span></div>
  </div>
  <div class="more-dismiss" data-action="close-more" aria-hidden="true" hidden></div><section class="tool-panel" id="tool-panel" hidden></section><div class="maybe-tool" id="maybe-tool"></div></div>`;
  $('#remote-note').value=state.noteText;
  syncDisplay(); renderTools();
}
const inputBlocked=()=>state.viewOnly||state.locked;
function syncDisplay() {
  const remote=$('#remote-display');
  remote.classList.toggle('actual',state.scale==='zoom');
  $('#mock-note').hidden=!state.noteOpen || state.desktopShown;
  const context=$('#remote-context');
  context.hidden=!state.remoteMenu;
  if(state.remoteMenu){context.style.left=`${Math.min(62,state.cursor.x)}%`;context.style.top=`${Math.min(75,state.cursor.y)}%`;}
  $('#view-only-badge').hidden=!state.viewOnly;
  $('#remote-note').readOnly=inputBlocked();
  $$('#remote-display button').forEach(b=>{if(b.dataset.action!=='unlock-demo')b.disabled=inputBlocked();});
  $('#demo-lock').hidden=!state.locked;
  const quality=$('#demo-quality');
  quality.hidden=!state.qualityMonitor||state.locked;
  quality.textContent=`画质预览 · ${qualityLabels[state.quality]}`;
  const cursor=$('#remote-cursor');
  cursor.hidden=!state.showCursor||state.locked;
  cursor.style.left=`${state.cursor.x}%`; cursor.style.top=`${state.cursor.y}%`;
}
const keyboardModes=[['ime','输入法'],['shortcuts','快捷键'],['physical','电脑键盘']];
const clusters=['1','ABC','DEF','GHI','JKL','MNO','PQRS','TUV','WXYZ'];
const kkey=(value,label=value,extra='',hint='')=>`<button type="button" class="kb-key ${extra}" data-key="${value}"${['backspace','space','enter','shift','clear'].includes(value)?` aria-label="${({backspace:'退格',space:'空格',enter:'回车',shift:'切换大小写',clear:'清空示例文字'})[value]}"`:''}>${hint?`<small>${hint}</small>`:''}<span>${label}</span></button>`;
function renderKeyboard(panel){
  const classic=rows=>`<div class="key-rows">${rows.map(row=>`<div class="key-row">${row.join('')}</div>`).join('')}</div>`;
  const regular=char=>kkey(char,char==='-'?'−':char);
  const footer=[kkey('symbols',state.symbols?'ABC':'符号','mod'),kkey('comma','，'),kkey('space','空格','space'),kkey('period','。'),kkey('enter','↵','enter')];
  let keys;
  if(state.keysTab==='shortcuts') keys=`<div class="key-shortcuts">${['Esc','Tab','Ctrl+A','Ctrl+C','Ctrl+V','Ctrl+S'].map(x=>kkey('shortcut-'+x,x,'mod')).join('')}</div>`;
  else if(state.symbols) keys=classic([Array.from('1234567890',regular),[kkey('comma','，'),kkey('period','。'),kkey('-','−'),kkey(':',':'),kkey('!','!'),kkey('?','?'),kkey('backspace','⌫','mod')],footer]);
  else if(state.keysTab==='ime' && state.keyboard==='9') keys=`<div class="nine-layout"><div class="nine-numbers">${Array.from('1234567890',regular).join('')}${kkey('-','−')}${kkey(':',':')}</div><div class="nine-punct">${kkey('comma','，')}${kkey('period','。')}${kkey('?','?')}${kkey('!','!')}</div><div class="nine-right"><div class="nine-letters">${clusters.map((g,i)=>g==='1'?kkey('space','分词','',1):kkey('group-'+g,g,'',i+1)).join('')}</div><div class="nine-actions">${kkey('backspace','⌫','mod')}${kkey('clear','清空','mod')}${kkey('0','0','mod')}${kkey('enter','↵','enter')}</div></div></div><div class="nine-foot">${kkey('symbols','符号','mod')}${kkey('space','空格','space')}</div>`;
  else keys=classic([...(state.keysTab==='physical'?[Array.from('1234567890',regular)]:[]),...['qwertyuiop','asdfghjkl','zxcvbnm'].map((r,i)=>{const letters=Array.from(r,(c,j)=>kkey(c,state.shift?c.toUpperCase():c,'',i===0?'1234567890'[j]:''));return i===2?[kkey('shift','⇧'+(state.shift?' ·':''),'mod'),...letters,kkey('backspace','⌫','mod')]:letters;}),footer]);
  panel.innerHTML=`<div class="kb-head"><div class="kb-tabs" role="group" aria-label="键盘类型">${keyboardModes.map(([k,v])=>`<button type="button" data-kb-tab="${k}" aria-pressed="${state.keysTab===k}">${v}</button>`).join('')}</div><button type="button" class="kb-close" data-action="close-keyboard" aria-label="关闭键盘">${icon('close')}</button></div>
    ${state.keysTab==='ime'?`<div class="kb-sub"><div class="segments" role="group" aria-label="键盘布局"><button type="button" data-layout="9" aria-pressed="${state.keyboard==='9'}">九键</button><button type="button" data-layout="26" aria-pressed="${state.keyboard==='26'}">26 键</button></div><span>示例记事本</span></div>`:''}
    <div class="kb-choices" ${state.group?'':'hidden'}>${state.group?Array.from(state.group,c=>kkey(c.toLowerCase(),c)).join(''):''}</div>${keys}`;
}
const qualityLabels=Object.fromEntries(settingQuality);
const moreSections={
  display:{title:'显示与画质',icon:'monitor',detail:()=>`${state.scale==='fit'?'适合屏幕':'放大画面'} · ${qualityLabels[state.quality]}${state.viewOnly?' · 仅观看':''}`},
  input:{title:'输入与外设',icon:'keyboard',detail:()=>state.mode==='touch'?'屏幕触控':'鼠标指针'},
  safety:{title:'安全与权限',icon:'shield',detail:()=>state.clipboardSync?'剪贴板开启':'剪贴板关闭'},
  connection:{title:'连接与工具',icon:'signal',detail:()=> '刷新画面 · 文件传输'},
  system:{title:'系统操作',icon:'sliders',detail:()=> '锁定桌面'},
};
const segment=(label,attr,options,current)=>`<div class="more-segments" role="group" aria-label="${label}">${options.map(([value,name])=>`<button type="button" data-${attr}="${value}" aria-pressed="${value===current}">${name}</button>`).join('')}</div>`;
const moreSwitch=(label,action,checked,detail='')=>`<button type="button" class="more-row more-switch" data-action="${action}" role="switch" aria-checked="${checked}"><span>${label}${detail?`<small>${detail}</small>`:''}</span><i aria-hidden="true"></i></button>`;
const moreRow=(label,glyph,action,detail='',disabled=false)=>`<button type="button" class="more-row" data-action="${action}" ${disabled?'disabled':''}>${icon(glyph)}<span>${label}</span>${detail?`<small>${detail}</small>`:icon('chev')}</button>`;
const pointerSegment=()=>segment('控制方式','pointer',settingMode,state.mode);
function renderMore(panel){
  const current=state.morePage, section=moreSections[current];
  const mobileMouse=()=>inPhone()?moreSwitch('虚拟鼠标','toggle-mouse',state.virtualMouse):'';
  const tile=(label,action,glyph,status)=>`<button type="button" data-action="${action}" ${typeof status==='boolean'?`aria-pressed="${status}"`:''}>${icon(glyph)}<span>${label}</span></button>`;
  let content;
  if(!section){
    content=`<div class="more-quick" role="group" aria-label="常用操作">
      ${tile('旋转屏幕','rotate-preview','rotate')}${tile(state.audio?'声音开启':'声音静音','toggle-audio',state.audio?'volume':'mute',state.audio)}${tile('退出远控','ask-disconnect','exit')}
    </div><div class="more-card more-control"><div class="more-field"><span>控制方式</span>${pointerSegment()}</div>${mobileMouse()}</div>
    <div class="more-card more-categories" role="group" aria-label="会话设置">${Object.entries(moreSections).map(([key,sec])=>`<button type="button" class="more-row" data-more-page="${key}">${icon(sec.icon)}<span>${sec.title}<small>${sec.detail()}</small></span>${icon('chev')}</button>`).join('')}</div>`;
  }else if(current==='display'){
    content=`<div class="more-card">
      ${moreSwitch('仅观看','toggle-view-only',state.viewOnly,'暂停鼠标和键盘输入')}
      <div class="more-field"><span>画面比例</span>${segment('画面比例','scale',settingScale,state.scale)}</div>
      <div class="more-field"><span>画质预设 <small>演示</small></span>${segment('画质预设','quality',Object.entries(qualityLabels),state.quality)}</div>
      ${moreSwitch('显示质量监测','toggle-quality-monitor',state.qualityMonitor,'在远程画面显示当前预设')}
      ${moreSwitch('显示远程指针','toggle-cursor',state.showCursor)}
    </div>`;
  }else if(current==='input'){
    content=`<div class="more-card"><div class="more-field"><span>控制方式</span>${pointerSegment()}</div>
      ${mobileMouse()}${inPhone()?moreSwitch('交换虚拟鼠标左右键','toggle-mouse-swap',state.swapMouse):''}
      <button type="button" class="more-row" data-tool="keyboard" ${inputBlocked()?'disabled':''}>${icon('keyboard')}<span>打开键盘和快捷键</span>${icon('chev')}</button>
    </div>`;
  }else if(current==='safety'){
    content=`<div class="more-card">
      ${moreSwitch('会话剪贴板','toggle-clipboard',state.clipboardSync,'仅用于演示键盘的复制和粘贴')}
      ${moreRow('会话结束后锁定桌面','lock','unavailable','待接入',true)}
    </div>`;
  }else if(current==='connection'){
    content=`<div class="more-card">${moreRow('刷新画面','refresh','refresh-preview')}${moreRow('文件传输','transfer','open-session-transfer','本地演示')}</div>
    <div class="more-card more-status">${icon('signal')}<div><strong>网络状态</strong><small>本地演示，未建立远程连接</small></div></div>`;
  }else{
    content=`<div class="more-card">
      ${moreRow(state.locked?'解锁示例桌面':'锁定示例桌面','lock',state.locked?'unlock-demo':'lock-demo')}
      ${moreRow('重启远程电脑','refresh','unavailable','待接入',true)}${moreRow('关闭远程电脑','exit','unavailable','待接入',true)}
    </div>`;
  }
  panel.innerHTML=`<div class="more-header">${section?`<button type="button" data-action="back-more" class="more-icon" aria-label="返回更多">${icon('back')}</button>`:''}<h3 id="more-title">${section?.title||'更多'}</h3><button type="button" data-action="close-more" class="more-icon" aria-label="关闭更多">${icon('close')}</button></div>
    <div class="more-body" data-menu-page="${current}">${content}</div>`;
}
function renderTools() {
  const tool=$('#tool-panel'), dock=$('#maybe-tool'), toggle=$('.dock-toggle',session);
  const lastBody=$('.more-body',tool);
  const scroll=lastBody?.dataset.menuPage===state.morePage?lastBody.scrollTop:null;
  const dockVisible=!inLandscape()||state.dockOpen;
  const moreOpen=state.tool==='more';
  dock.hidden=!dockVisible;
  toggle.setAttribute('aria-expanded',String(dockVisible));
  toggle.setAttribute('aria-label',dockVisible?'收起 Dock':'显示 Dock');
  const mouse=$('#virtual-mouse');
  mouse.hidden=!inPhone()||!state.virtualMouse||state.tool==='keyboard'||inputBlocked();
  if(!state.mousePosition){mouse.style.removeProperty('left');mouse.style.removeProperty('top');}
  dock.innerHTML=`<div class="session-tools" role="group" aria-label="远控工具"><button type="button" class="tool-btn" data-action="show-desktop" aria-pressed="${state.desktopShown}" ${inputBlocked()?'disabled':''}>${icon('monitor')}${state.desktopShown?'恢复窗口':'显示桌面'}</button>${toolInfo.map(item=>`<button type="button" class="tool-btn" data-tool="${item.key}" aria-expanded="${state.tool===item.key}" aria-controls="tool-panel" ${item.key==='keyboard'&&inputBlocked()?'disabled':''}>${icon(item.icon)}${item.label}</button>`).join('')}</div>`;
  tool.classList.toggle('keyboard-panel',state.tool==='keyboard');
  tool.classList.toggle('more-panel',moreOpen);
  if(moreOpen) tool.setAttribute('aria-labelledby','more-title'); else tool.removeAttribute('aria-labelledby');
  session.classList.toggle('keyboard-open',state.tool==='keyboard');
  session.classList.toggle('more-open',moreOpen);
  $('.more-dismiss',session).hidden=!moreOpen;
  tool.hidden=!state.tool;
  if(!state.tool){tool.innerHTML='';return;}
  if(state.tool==='keyboard')renderKeyboard(tool);
  if(moreOpen){renderMore(tool);if(scroll!==null) $('.more-body',tool).scrollTop=scroll;}
}
function closeMore(){
  state.tool=null;renderTools();
  $('.session-tools [data-tool="more"]').focus({preventScroll:true});
}
function backMore(){
  state.morePage='main';renderTools();
  $('.more-body').scrollTop=state.moreScroll;
  $(`[data-more-page="${state.moreBack}"]`)?.focus({preventScroll:true});
}
function updateMore(action){
  syncDisplay();renderTools();
  $(`#tool-panel [data-action="${action}"]`)?.focus({preventScroll:true});
}
function handleKey(key) {
  if(inputBlocked())return;
  if(key.startsWith('group-')) {state.group=key.slice(6);renderKeyboard($('#tool-panel'));return;}
  if(key==='shift'||key==='symbols') {if(key==='shift')state.shift=!state.shift;else state.symbols=!state.symbols;state.group=null;renderKeyboard($('#tool-panel'));return;}
  const note=$('#remote-note'); const start=note.selectionStart,end=note.selectionEnd;
  if(key.startsWith('shortcut-')) {
    const shortcut=key.slice(9);
    if(shortcut==='Esc'){state.tool=null;renderTools();$('[data-tool="keyboard"]').focus();return;}
    if(shortcut==='Ctrl+A')note.setSelectionRange(0,note.value.length);
    if(shortcut==='Ctrl+C'&&state.clipboardSync)state.demoClipboard=note.value.slice(start,end);
    if(shortcut==='Ctrl+V' && state.clipboardSync && state.demoClipboard)note.setRangeText(state.demoClipboard,start,end,'end');
    if(shortcut==='Tab')note.setRangeText('\t',start,end,'end');
    state.noteText=note.value;toast('演示快捷键：'+shortcut);return;
  }
  if(key==='clear'){note.value='';note.setSelectionRange(0,0);}
  else if(key==='backspace')note.setRangeText('',start===end?Math.max(0,start-1):start,end,'end');
  else {const glyph=({comma:'，',period:'。',space:' ',enter:'\n'})[key] ?? (state.shift?key.toUpperCase():key);note.setRangeText(glyph,start,end,'end');}
  state.noteText=note.value;
  if(state.group || state.shift){state.shift=false;state.group=null;renderKeyboard($('#tool-panel'));}
}
function endSession() {
  const device=state.active;
  if (!device) return;
  dialog.close('disconnected');
  state.history.unshift({device, time:'刚刚', caption:'演示会话 · 已结束', key:`s${Date.now()}`});
  Object.assign(state,{active:null,tool:null,page:'connect'});
  app.classList.remove('session-open'); session.hidden=true; session.replaceChildren(); renderPage(true); toast('已断开演示会话');
}
function saveAppearance(){try{localStorage.setItem('deskbridge-appearance-v2',JSON.stringify({theme:state.theme,opacity:state.opacity,keyboard:state.keyboard,wallpapers:state.wallpapers,wallpaperRevision:7,defaultMode:state.defaultMode,defaults:state.defaults}));}catch{}}
function setTheme(value) {
  state.theme=value; document.body.dataset.theme=value; app.dataset.theme=value;
  $$('[data-theme-choice]').forEach(b=>b.setAttribute('aria-pressed',b.dataset.themeChoice===value));saveAppearance();
}
function setOpacity(value){
  state.opacity=Math.min(100,Math.max(0,Number(value)));
  const style=document.body.style;
  style.setProperty('--transparency',`${state.opacity}%`);
  const frost=1-state.opacity/100;
  style.setProperty('--home-filter',frost===0?'none':`blur(${(24*frost).toFixed(2)}px) saturate(${(1+.30*frost).toFixed(2)})`);
  style.setProperty('--session-filter',frost===0?'none':`blur(${(34*frost).toFixed(2)}px) saturate(${(1+.44*frost).toFixed(2)})`);
  const input=$('#panel-opacity');if(input){input.value=state.opacity;input.style.setProperty('--fill',state.opacity+'%');$('#panel-value').textContent=state.opacity+'%';}saveAppearance();
}
function showIdError(message) {
  const error = $('#id-error'); error.textContent = message; error.hidden=false;
  $('#device-id').setAttribute('aria-invalid','true'); $('#device-id').focus();
}
main.addEventListener('contextmenu',e=>{
  const card=e.target.closest('.device-card');if(!card)return;
  e.preventDefault();
  const rect=card.getBoundingClientRect();
  openDeviceMenu(getDevice(card.dataset.device),card,e.clientX||rect.left+10,e.clientY||rect.bottom);
});
document.addEventListener('pointerdown',e=>{if(!deviceMenu.contains(e.target))closeDeviceMenu();});
document.addEventListener('scroll',()=>{
  if(!menuTrigger||!menuAnchor)return;
  const now=menuTrigger.getBoundingClientRect();
  if(!menuTrigger.isConnected||Math.abs(now.x-menuAnchor.x)>1||Math.abs(now.y-menuAnchor.y)>1)closeDeviceMenu();
},true);
window.addEventListener('resize',()=>closeDeviceMenu());
document.addEventListener('keydown',e=>{if(e.key==='Escape'&&!deviceMenu.hidden){e.preventDefault();closeDeviceMenu(true);}});
dialog.addEventListener('submit',e=>{
  if(e.target.id!=='device-name-form')return;
  e.preventDefault();finishDevicePreference(getDevice(e.target.dataset.deviceKey),{alias:$('#device-alias',dialog).value.trim()},'name');
});
dialog.addEventListener('change',e=>{if(e.target.id==='wall-file')importCardWallpaper(e.target);if(e.target.id==='transfer-files')prepareTransfer(e.target);});
document.addEventListener('click', e => {
  const b=e.target.closest('button, .more-dismiss');
  if(!b) return;
  if(b.dataset.preview){
    setPreview(b.dataset.preview); return;
  }
  if(b.dataset.appWall&&(isPreset(b.dataset.appWall)||b.dataset.appWall==='base')){
    state.wallpapers[wallSlot()]=b.dataset.appWall;applyAppWallpaper();saveAppearance();
    const reset=$('.pref-reset',main);if(reset)reset.textContent=b.dataset.appWall==='base'?'原有壁纸已启用':'恢复原有壁纸';return;
  }
  if(b.dataset.settingSection){showSettingsSection(b.dataset.settingSection);return;}
  if(b.dataset.prefSwitch && typeof state.defaults[b.dataset.prefSwitch]==='boolean'){
    const key=b.dataset.prefSwitch;state.defaults[key]=!state.defaults[key];b.setAttribute('aria-checked',state.defaults[key]);saveAppearance();return;
  }
  if(b.dataset.deviceName){openDeviceName(getDevice(b.dataset.deviceName));return;}
  if(b.dataset.deviceWall){openDeviceWallpaper(getDevice(b.dataset.deviceWall));return;}
  if(b.dataset.deviceReset){
    const device=getDevice(b.dataset.deviceReset);
    if(b.closest('dialog'))finishDevicePreference(device,{wallpaper:null},'wall');
    else {closeDeviceMenu();if(writeDevicePref(device,{wallpaper:null}))refreshDeviceCard(device,'wall');else toast('浏览器无法保存此更改');}
    return;
  }
  if(isPreset(b.dataset.cardWall)){
    finishDevicePreference(getDevice(b.closest('.card-wall-editor').dataset.deviceKey),{wallpaper:b.dataset.cardWall},'wall');return;
  }
  if(b.dataset.themeChoice){setTheme(b.dataset.themeChoice);return;}
  if(b.dataset.layout || b.dataset.kbTab){if(b.dataset.layout){state.keyboard=b.dataset.layout;saveAppearance();}else state.keysTab=b.dataset.kbTab;state.group=null;state.shift=false;state.symbols=false;renderKeyboard($('#tool-panel'));const attr=b.dataset.layout?'layout':'kb-tab';$(`[data-${attr}="${b.dataset.layout||b.dataset.kbTab}"]`).focus();return;}
  if(b.dataset.key){handleKey(b.dataset.key);return;}
  if(b.dataset.page){if(b.dataset.page==='settings'&&state.page!=='settings')state.settingsDetail=false;state.page=b.dataset.page;renderPage(true);return;}
  if(b.dataset.transfer){openTransfer(getDevice(b.dataset.transfer),b);return;}
  if(b.dataset.connect){showAuth(getDevice(b.dataset.connect),b);return;}
  if(b.dataset.morePage){
    state.moreScroll=$('.more-body').scrollTop;state.moreBack=b.dataset.morePage;state.morePage=b.dataset.morePage;
    renderTools();$('[data-action="back-more"]').focus({preventScroll:true});return;
  }
  if(b.dataset.tool){
    if(b.dataset.tool==='keyboard'&&inputBlocked())return;
    state.tool=state.tool===b.dataset.tool?null:b.dataset.tool;
    if(state.tool==='more'){state.morePage='main';state.moreScroll=0;state.moreBack=null;}
    if(state.tool==='keyboard'){state.desktopShown=false;state.noteOpen=true;syncDisplay();}
    renderTools();
    (state.tool==='keyboard'?$('.kb-close'):state.tool==='more'?$('[data-action="close-more"].more-icon'):$(`.session-tools [data-tool="${b.dataset.tool}"]`)).focus({preventScroll:true});
    return;
  }
  if(b.dataset.pointer){state.mode=b.dataset.pointer;renderTools();$(`[data-pointer="${state.mode}"]`).focus({preventScroll:true});return;}
  if(b.dataset.quality){state.quality=b.dataset.quality;syncDisplay();renderTools();$(`[data-quality="${state.quality}"]`).focus({preventScroll:true});return;}
  if(b.dataset.scale){state.scale=b.dataset.scale;syncDisplay();renderTools();$(`[data-scale="${state.scale}"]`).focus();return;}
  switch(b.dataset.action){
    case 'fill-id': {
      const field=$('#device-id'); field.value=state.id=deviceData[0].id; field.setAttribute('aria-invalid','false'); $('#id-error').hidden=true; field.focus(); break;
    }
    case 'cancel-dialog': clearTimeout(phaseTimer);state.pending=null;stopTransfer(true);dialog.close('cancel');connectFrom?.focus();break;
    case 'open-session-transfer': openTransfer(state.active,b);break;
    case 'start-transfer': startTransfer();break;
    case 'stop-transfer': stopTransfer();$('[data-action="start-transfer"]',dialog).focus();break;
    case 'start-session': runConnection();break;
    case 'ask-disconnect':
      connectFrom=b;
      showDialog('断开连接？',`与${deviceName(state.active)}的演示会话将结束。`,'',button('继续连接','cancel-dialog')+button('断开连接','disconnect','danger-btn'));
      $('[data-action="cancel-dialog"].secondary-btn',dialog).focus(); break;
    case 'disconnect': endSession();break;
    case 'close-more': closeMore();break;
    case 'back-more': backMore();break;
    case 'toggle-view-only': state.viewOnly=!state.viewOnly;state.remoteMenu=false;updateMore('toggle-view-only');break;
    case 'toggle-quality-monitor': state.qualityMonitor=!state.qualityMonitor;updateMore('toggle-quality-monitor');break;
    case 'toggle-cursor': state.showCursor=!state.showCursor;updateMore('toggle-cursor');break;
    case 'toggle-mouse-swap': state.swapMouse=!state.swapMouse;updateMore('toggle-mouse-swap');break;
    case 'toggle-clipboard': state.clipboardSync=!state.clipboardSync;if(!state.clipboardSync)state.demoClipboard='';updateMore('toggle-clipboard');break;
    case 'refresh-preview':
      state.remoteMenu=false;state.cursor={x:63,y:49};state.mousePosition=null;syncDisplay();
      closeMore();toast('已刷新示例画面');break;
    case 'lock-demo':
      state.locked=true;state.remoteMenu=false;syncDisplay();closeMore();$('[data-action="unlock-demo"]',session).focus({preventScroll:true});break;
    case 'unlock-demo':
      state.locked=false;updateMore('lock-demo');
      if(!state.tool) $('#session-title').focus({preventScroll:true});break;
    case 'toggle-dock':
      state.dockOpen=!state.dockOpen; if(!state.dockOpen)state.tool=null; renderTools(); break;
    case 'rotate-preview':
      setPreview(inLandscape()?'phone':'landscape');
      (inLandscape()?$('.dock-toggle',session):$('[data-tool="more"]',session)).focus({preventScroll:true}); break;
    case 'toggle-audio':
      state.audio=!state.audio;renderTools();$('[data-action="toggle-audio"]').focus({preventScroll:true});break;
    case 'toggle-mouse':
      state.virtualMouse=!state.virtualMouse;state.mousePosition=null;renderTools();$('[data-action="toggle-mouse"]').focus({preventScroll:true});break;
    case 'demo-note':
      if(inputBlocked())break;
      state.noteOpen=true;state.desktopShown=false;state.remoteMenu=false;syncDisplay();
      $('[data-action="show-desktop"]').setAttribute('aria-pressed','false');
      $('[data-action="show-desktop"]').lastChild.textContent='显示桌面';
      $('#remote-note').focus({preventScroll:true});break;
    case 'demo-close-note': if(inputBlocked())break;state.noteOpen=false;syncDisplay();break;
    case 'theme': showSettingsSection('appearance');break;
    case 'settings-back': showSettingsSection(state.settingsSection,false);break;
    case 'show-desktop': if(inputBlocked())break;state.desktopShown=!state.desktopShown;state.tool=null;state.group=null;syncDisplay();renderTools();$('[data-action="show-desktop"]').focus();break;
    case 'close-keyboard': state.tool=null;state.group=null;renderTools();$('[data-tool="keyboard"]').focus();break;
  }
});
let bumpTimer=0, spring=0, springValue=0, velocity=0, target=0;
function bumpSlider(el){clearTimeout(bumpTimer);el.classList.add('range-pop');bumpTimer=setTimeout(()=>el.classList.remove('range-pop'),200);}
function stopSpring(){if(spring)cancelAnimationFrame(spring);spring=0;velocity=0;}
document.addEventListener('pointerdown', e=>{if(e.target.id==='panel-opacity')stopSpring();});
document.addEventListener('keydown', e=>{if(e.key==='Escape' && state.tool==='more' && !dialog.open){e.preventDefault();if(state.morePage==='main')closeMore();else backMore();}});
document.addEventListener('keydown', e=>{if(e.target.id==='panel-opacity' && ['ArrowLeft','ArrowRight','ArrowUp','ArrowDown','Home','End','PageUp','PageDown'].includes(e.key)){stopSpring();bumpSlider(e.target);}});
document.addEventListener('wheel',e=>{
  const range=e.target;
  if(range.id!=='panel-opacity'||range!==document.activeElement||!e.deltaY||e.ctrlKey)return;
  e.preventDefault();bumpSlider(range);
  if(!spring){springValue=state.opacity;target=state.opacity;}
  target=Math.max(0,Math.min(100,target+(e.deltaY<0?5:-5)));
  if(matchMedia('(prefers-reduced-motion: reduce)').matches){setOpacity(target);return;}
  function frame(){
    if(!range.isConnected){stopSpring();return;}
    velocity=(velocity+(target-springValue)*.19)*.71;springValue+=velocity;
    if(Math.abs(target-springValue)<.25&&Math.abs(velocity)<.25){setOpacity(target);stopSpring();return;}
    setOpacity(Math.round(springValue));spring=requestAnimationFrame(frame);
  }
  if(!spring)spring=requestAnimationFrame(frame);
},{passive:false});
document.addEventListener('error',e=>{const img=e.target;if(!img.matches?.('.device-cover img'))return;if(img.dataset.fallback){const src=img.dataset.fallback;delete img.dataset.fallback;img.src=src;}else img.hidden=true;},true);
document.addEventListener('input', e => {
  if(e.target.id==='panel-opacity'){setOpacity(e.target.value);return;}
  if(e.target.id==='device-id'){
    let input=e.target;
    const count=input.value.slice(0,input.selectionStart).replace(/\D/g,'').length;
    const formatted=formatID(input.value);
    if(input.value!==formatted){
      input.value=formatted;
      let pos=0, seen=0;
      while(pos<formatted.length&&seen<count){ if(formatted[pos]!==' ') seen++; pos++; }
      if(pos===formatted.length-1&&formatted[pos]===' ')pos++;
      input.setSelectionRange(pos,pos);
    }
    state.id=input.value;input.setAttribute('aria-invalid','false');$('#id-error').hidden=true;
  }
  if(e.target.id==='remote-note') state.noteText=e.target.value;
});
document.addEventListener('change',e=>{
  const key=e.target.dataset.prefSelect;
  if(!key || !prefOptions[key]?.some(([value])=>value===e.target.value))return;
  if(key==='defaultMode' || key==='keyboard')state[key]=e.target.value;
  else state.defaults[key]=e.target.value;
  saveAppearance();
});
document.addEventListener('submit',e=>{
  if(e.target.id==='connect-form'){
    e.preventDefault();
    const device=deviceData.find(d=>d.id===state.id);
    if(!device){showIdError(state.id.length<11?'请输入 9 位示例设备 ID。':'此原型只连接示例设备。');return;}
    showAuth(device,e.submitter);
  }
});
dialog.addEventListener('cancel',()=>{clearTimeout(phaseTimer);state.pending=null;stopTransfer(true);});
let drag = null;
const clamp = (n,min,max)=>Math.min(max,Math.max(min,n));
function setPreview(view){
  const changed=showcase.dataset.view!==view;
  showcase.dataset.view=view;
  applyAppWallpaper();
  if(changed&&state.page==='settings'&&!state.active){const settings=$('.wall-settings',main);if(settings)settings.outerHTML=renderWallSettings();}
  $$('[data-preview]').forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.preview===view)));
  if(changed && state.active){
    Object.assign(state,{dockOpen:false,tool:null,mousePosition:null,remoteMenu:false});
    drag=null;syncDisplay();renderTools();
  }
}
function mouseClick(kind,virtual=false){
  if(inputBlocked())return;
  if(virtual&&state.swapMouse)kind=kind==='left'?'right':'left';
  const screen=$('#remote-display');
  if(kind==='right') {state.remoteMenu=!state.remoteMenu;syncDisplay();return;}
  const {x,y,width,height}=screen.getBoundingClientRect();
  const target=document.elementsFromPoint(x+screen.clientLeft+screen.clientWidth*state.cursor.x/100,y+screen.clientTop+screen.clientHeight*state.cursor.y/100).find(el=>screen.contains(el));
  if(state.remoteMenu&&!target?.closest('.remote-context')){state.remoteMenu=false;syncDisplay();return;}
  const action=target?.closest('#remote-display button');
  if(action) action.click();
  else if(target?.id==='remote-note')target.focus({preventScroll:true});
}
function moveCursor(x,y){
  state.cursor={x:clamp(x,0,99),y:clamp(y,0,99)};
  syncDisplay();
}
session.addEventListener('pointerdown',e=>{
  if(e.button!==0 || drag || inputBlocked())return;
  const mouse=e.target.closest('#virtual-mouse');
  const screen=e.target.closest('#remote-display');
  if(!mouse&&!screen)return;
  if(!mouse&&(state.mode==='touch'||e.target.closest('.remote-context'))){
    const bounds=screen.getBoundingClientRect();
    moveCursor((e.clientX-bounds.x)/bounds.width*100,(e.clientY-bounds.y)/bounds.height*100);
    if(state.remoteMenu&&!e.target.closest('.remote-context')){state.remoteMenu=false;syncDisplay();}
    return;
  }
  const {width,height}=$('#remote-display').getBoundingClientRect();
  const pad=mouse?.getBoundingClientRect(),stage=$('.session-stage').getBoundingClientRect();
  drag={id:e.pointerId,x:e.clientX,y:e.clientY,cx:state.cursor.x,cy:state.cursor.y,width,height,mouse,pad,stage,moved:false,kind:mouse?e.target.closest('[data-mouse-click]')?.dataset.mouseClick:'left'};
  e.preventDefault();
  (mouse||screen).setPointerCapture(e.pointerId);
});
session.addEventListener('pointermove',e=>{
  if(!drag||e.pointerId!==drag.id)return;
  const dx=e.clientX-drag.x,dy=e.clientY-drag.y;
  if(!drag.moved && Math.hypot(dx,dy)<5)return;
  drag.moved=true;
  state.remoteMenu=false;
  if(drag.mouse){
    const {stage,pad,mouse}=drag;
    const x=clamp(pad.left-stage.left+dx,5,stage.width-pad.width-5);
    const y=clamp(pad.top-stage.top+dy,5,stage.height-pad.height-5);
    state.mousePosition={x,y};mouse.style.left=x+'px';mouse.style.top=y+'px';
  }
  moveCursor(drag.cx+dx/drag.width*100,drag.cy+dy/drag.height*100);
});
session.addEventListener('pointerup',e=>{
  if(!drag||e.pointerId!==drag.id)return;
  const completed=drag;drag=null;
  if(!completed.moved&&completed.kind)mouseClick(completed.kind,!!completed.mouse);
});
for (const event of ['pointercancel','lostpointercapture']) session.addEventListener(event,e=>{if(drag?.id===e.pointerId)drag=null;});
session.addEventListener('click',e=>{
  const key=e.target.closest('[data-mouse-click]');
  if(key&&e.detail===0)mouseClick(key.dataset.mouseClick,true);
});
const touchLandscape=matchMedia('(orientation:landscape) and (pointer:coarse) and (max-height:600px)');
setPreview(touchLandscape.matches?'landscape':matchMedia('(max-width:650px)').matches?'phone':'desktop');
try{const p=JSON.parse(localStorage.getItem('deskbridge-appearance-v2'));if(p){if(['light','dark','ivory'].includes(p.theme))state.theme=p.theme;if(Number.isFinite(p.opacity))state.opacity=p.opacity;if(['9','26'].includes(p.keyboard))state.keyboard=p.keyboard;if(prefOptions.defaultMode.some(([value])=>value===p.defaultMode))state.defaultMode=p.defaultMode;for(const key of Object.keys(state.defaults)){const val=p.defaults?.[key];if(typeof state.defaults[key]==='boolean'?typeof val==='boolean':prefOptions[key].some(([value])=>value===val))state.defaults[key]=val;}for(const slot of ['wide','phone'])if((slot==='phone'||p.wallpaperRevision===7)&&(p.wallpapers?.[slot]==='base'||isPreset(p.wallpapers?.[slot])))state.wallpapers[slot]=p.wallpapers[slot];}}catch{}
try{
  const saved=JSON.parse(localStorage.getItem('deskbridge-device-preferences'));
  for(const device of deviceData){
    const pref=saved?.[device.key];if(!pref)continue;
    state.devicePrefs[device.key]={alias:typeof pref.alias==='string'?pref.alias.trim().slice(0,28):'',wallpaper:isPreset(pref.wallpaper)||isCustomImage(pref.wallpaper)?pref.wallpaper:null};
  }
}catch{}
renderPage();applyAppWallpaper();setTheme(state.theme);setOpacity(state.opacity);
