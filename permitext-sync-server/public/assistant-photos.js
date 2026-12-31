// Match the private JPEG wire format used by the native Assistant.
const limit = 4;
const url = photo => 'data:image/jpeg;base64,' + photo.dataBase64;
const element = (tag, className, text = '') => {
  const item = document.createElement(tag);
  item.className = className;
  item.textContent = text;
  return item;
};
function button(text, label, run) {
  const item = element('button', 'photo-button', text);
  item.type = 'button';
  item.title = label;
  item.setAttribute('aria-label', label);
  item.onclick = run;
  return item;
}

export async function encodePhoto(file) {
  if (!file.type.startsWith('image/') || file.type === 'image/svg+xml' || file.size > 32 * 1024 * 1024)
    throw Error('Choose a photo or screenshot up to 32 MB.');
  const bitmap = await createImageBitmap(file).catch(() => {
    throw Error('Cannot read this image. Try JPEG, PNG or WebP.');
  });
  try {
    const canvas = document.createElement('canvas');
    const ctx = canvas.getContext('2d', {alpha:false});
    // Re-render pixels only, without original EXIF, location or file names.
    for (let edge = 2000; edge >= 320; edge = Math.floor(edge * .78)) {
      const ratio = Math.min(1, edge / Math.max(bitmap.width, bitmap.height));
      canvas.width = Math.max(1, Math.round(bitmap.width * ratio));
      canvas.height = Math.max(1, Math.round(bitmap.height * ratio));
      ctx.fillStyle = '#fff';
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
      for (const quality of [.9,.78,.64,.5]) {
        const dataBase64 = canvas.toDataURL('image/jpeg', quality).split(',')[1];
        if (dataBase64 && dataBase64.length <= 220000) return {id:crypto.randomUUID(), dataBase64};
      }
    }
    throw Error('Try a smaller image.');
  } finally { bitmap.close(); }
}

function overlay(owner, label) {
  const dialog = element('dialog', 'assistant-photo-viewer');
  dialog.setAttribute('aria-label', label);
  owner.append(dialog);
  dialog.onclose = () => dialog.remove();
  return dialog;
}

function preview(owner, photos, index) {
  const dialog = overlay(owner, 'Image preview');
  const stage = element('div','photo-stage');
  const image = element('img','');
  image.draggable = false;
  stage.append(image);
  const bar = element('div','photo-bar');
  const count = element('span','');
  count.setAttribute('aria-live','polite');
  let zoom = 1, x = 0, y = 0, distance = 0, start, lastTap = 0;
  const points = new Map();
  function draw(scale) {
    zoom = Math.max(1, Math.min(8, scale));
    const bound = (value, size) => Math.sign(value) * Math.min(Math.abs(value), size * (zoom-1)/2);
    x = bound(x, stage.clientWidth);
    y = bound(y, stage.clientHeight);
    image.style.transform = 'translate('+x+'px,'+y+'px) scale('+zoom+')';
  }
  function show(next) {
    index = (next + photos.length) % photos.length;
    count.textContent = (index+1) + ' / ' + photos.length;
    image.alt = 'Image ' + (index+1);
    image.src = url(photos[index]);
    draw(1);
  }
  const prev = button('‹','Previous image',()=>show(index-1));
  const next = button('›','Next image',()=>show(index+1));
  prev.hidden = next.hidden = photos.length === 1;
  bar.append(prev,count,next,button('−','Zoom out',()=>draw(zoom/1.5)),
    button('+','Zoom in',()=>draw(zoom*1.5)),button('×','Close preview',()=>dialog.close()));
  dialog.append(stage,bar);
  dialog.onkeydown = e => {
    if (e.key === 'ArrowRight') show(index+1);
    if (e.key === 'ArrowLeft') show(index-1);
  };
  const span = () => {
    const [a,b] = points.values();
    return Math.hypot(a.clientX-b.clientX,a.clientY-b.clientY);
  };
  stage.onpointerdown = e => {
    stage.setPointerCapture(e.pointerId);
    points.set(e.pointerId,e);
    start = points.size === 1 ? e : null;
    if (points.size === 2) distance = span();
  };
  stage.onpointermove = e => {
    const old = points.get(e.pointerId);
    if (!old) return;
    points.set(e.pointerId,e);
    if (points.size === 2) {
      const now = span();
      if (distance) draw(zoom * now / distance);
      distance = now;
    } else if (zoom > 1) {
      x += e.clientX-old.clientX;
      y += e.clientY-old.clientY;
      draw(zoom);
    }
  };
  stage.onpointercancel = e => { points.delete(e.pointerId); start = null; };
  stage.onpointerup = e => {
    points.delete(e.pointerId);
    if (!start) return;
    const dx = e.clientX-start.clientX, dy = e.clientY-start.clientY;
    if (Math.hypot(dx,dy)<10) {
      if (Date.now()-lastTap<320) { draw(zoom>1 ? 1 : 2.5); lastTap=0; }
      else lastTap=Date.now();
    } else if (zoom===1 && Math.abs(dx)>55 && Math.abs(dx)>Math.abs(dy)) show(index-Math.sign(dx));
    else if (zoom===1 && dy>80) dialog.close();
    start=null;
  };
  dialog.showModal();
  show(index);
}

export function photoStrip(photos, remove) {
  const strip = element('div','assistant-photos');
  photos.forEach((photo,index)=>{
    const cell = element('div','photo-cell');
    const open = button('', 'Preview image '+(index+1),()=>preview(strip,photos,index));
    const img = element('img','');
    img.alt = '';
    img.src = url(photo);
    open.append(img);
    cell.append(open);
    if (remove) cell.append(button('×','Remove image '+(index+1),()=>remove(index)));
    strip.append(cell);
  });
  return strip;
}

export function photoComposer({composer, input, initial, change, notice, update, current}) {
  let photos = initial || [], processing = false, disabled = false, stream;
  const tray = element('div','photo-tray');
  const tools = element('div','photo-tools');
  const menu = element('div','photo-menu');
  const toggle = button('+','Attach images',()=>setOpen(menu.hidden));
  function setOpen(open) {
    menu.hidden = !open;
    toggle.setAttribute('aria-expanded',String(open));
  }
  setOpen(false);
  function render(next) {
    photos = next;
    tray.replaceChildren();
    if (photos.length) tray.append(photoStrip(photos,i=>{
      if (!disabled && !processing) render(photos.filter((_,n)=>n!==i));
    }));
    change(photos);
    update();
  }
  async function add(files) {
    if (!current() || disabled || processing || !files.length) return;
    if (photos.length + files.length > limit) return notice('Attach up to four images per question.',true);
    processing = true;
    update();
    notice('Preparing images…');
    try {
      const added = [];
      for (const file of files) added.push(await encodePhoto(file));
      if (!current()) return;
      render([...photos,...added]);
      notice('');
      input.focus();
    } catch(error) { if (current()) notice(error.message,true); }
    finally { processing=false; update(); }
  }
  function picker(camera) {
    const field = element('input','');
    field.type='file';
    field.accept='image/*';
    field.multiple=!camera;
    if (camera) field.setAttribute('capture','environment');
    field.onchange=()=>add([...field.files]);
    field.click();
  }
  function stop() {
    stream?.getTracks().forEach(track=>track.stop());
    stream = null;
  }
  async function camera() {
    setOpen(false);
    if (matchMedia('(pointer: coarse)').matches || !navigator.mediaDevices?.getUserMedia) return picker(true);
    const dialog = overlay(tools,'Camera');
    const video = element('video','');
    video.autoplay = video.muted = video.playsInline = true;
    const capture = button('Take photo','Take photo',()=>{
      const canvas = element('canvas','');
      canvas.width=video.videoWidth;
      canvas.height=video.videoHeight;
      canvas.getContext('2d').drawImage(video,0,0);
      canvas.toBlob(file=>file && add([file]),'image/jpeg',.96);
      dialog.close();
    });
    capture.disabled=true;
    video.onloadeddata=()=>{capture.disabled=false;};
    const bar=element('div','photo-bar');
    bar.append(button('Cancel','Cancel camera',()=>dialog.close()),capture);
    dialog.append(video,bar);
    dialog.addEventListener('close',stop);
    dialog.showModal();
    try {
      const media=await navigator.mediaDevices.getUserMedia({video:{width:{ideal:1920}},audio:false});
      if (!current() || !dialog.open) return media.getTracks().forEach(track=>track.stop());
      stream=media;
      video.srcObject=stream;
    } catch {
      if (dialog.open) { dialog.close(); notice('Camera unavailable. Allow camera access or choose Photos instead.',true); }
    }
  }
  menu.append(button('Camera','Camera',camera),button('Photos','Photos',()=>{setOpen(false);picker(false);}));
  tools.append(toggle,menu);
  tools.onkeydown=e=>{if(e.key==='Escape'&&!menu.hidden){e.stopPropagation();setOpen(false);toggle.focus();}};
  tools.onfocusout=e=>{if(!tools.contains(e.relatedTarget))setOpen(false);};
  composer.prepend(tray);
  input.before(tools);
  composer.classList.add('has-photo-tools');
  composer.addEventListener('paste',e=>{
    const files=[...e.clipboardData.files].filter(file=>file.type.startsWith('image/'));
    if(files.length){e.preventDefault();add(files);}
  });
  composer.ondragover=e=>{if(e.dataTransfer.types.includes('Files')){e.preventDefault();composer.classList.add('photo-drop');}};
  composer.ondragleave=()=>composer.classList.remove('photo-drop');
  composer.ondrop=e=>{
    composer.classList.remove('photo-drop');
    if(e.dataTransfer.files.length){e.preventDefault();add([...e.dataTransfer.files]);}
  };
  if (photos.length) tray.append(photoStrip(photos,i=>{if(!disabled&&!processing)render(photos.filter((_,n)=>n!==i));}));
  return {
    get photos(){return photos;},
    get processing(){return processing;},
    sync(locked,sending){
      disabled=locked;
      toggle.disabled=locked||processing||photos.length>=limit;
      tray.hidden=sending;
      if(toggle.disabled)setOpen(false);
    },
    clear:()=>render([]),
    dispose:stop
  };
}
