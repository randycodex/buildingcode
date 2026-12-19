function anchorFor(editor) {
  const {selection,doc}=editor.state;
  if(selection.empty || selection.$from.parent!==selection.$to.parent || !selection.$from.parent.isTextblock) return null;
  const label=doc.textBetween(selection.from,selection.to,'\n','\n');
  if(!label.trim() || label.length>240 || label!==label.trim()) return null;
  return {anchorKind:'report-comment',anchorID:selection.$from.parent.attrs.id,label,snapshotHash:String(selection.$from.parentOffset)};
}

function locate(editor,anchor) {
  if(!anchor?.label)return null;
  let range=null;
  editor.state.doc.forEach((node,pos)=>{
    if(node.attrs.id!==anchor.anchorID || !node.isTextblock)return;
    const text=node.textBetween(0,node.content.size,'','\n');
    let offset=Number(anchor.snapshotHash);
    if(!Number.isSafeInteger(offset) || offset<0 || text.slice(offset,offset+anchor.label.length)!==anchor.label) {
      offset=text.indexOf(anchor.label);
      if(offset<0 || offset!==text.lastIndexOf(anchor.label)) return;
    }
    range={from:pos+1+offset,to:pos+1+offset+anchor.label.length};
  });
  return range;
}

export function openReportReview({host,editor,draft,load,save,request,current,allowed}) {
  const dialog=document.createElement('dialog');
  dialog.className='report-branding report-review-dialog';
  dialog.innerHTML=`<form><header><h2>Review</h2><button type="button" data-close aria-label="Close">×</button></header>
    <section><small class="wide">Comments and suggestions are visible to project members with review access. They stay out of exports.</small>
    <blockquote class="wide"></blockquote>
    <label>Review type<select><option>Comment</option><option>Suggest replacement</option></select></label>
    <label class="wide">Message or replacement text<textarea required maxlength="2000" rows="3"></textarea></label>
    <button type="submit">Post to project</button>
    <div class="wide" data-threads></div></section><output role="status"></output></form>`;
  const find=s=>dialog.querySelector(s);
  const output=find('output'),threads=find('[data-threads]'),field=find('textarea'),kind=find('select');
  const anchor=anchorFor(editor);
  find('blockquote').textContent=anchor?.label || 'Whole report · Select up to 240 characters in one paragraph to review a passage.';
  kind.options[1].disabled=!anchor;
  find('[type=submit]').disabled=!allowed('project.review.request');
  find('[data-close]').onclick=()=>dialog.close();
  dialog.onclose=()=>dialog.remove();
  dialog.onkeydown=e=>e.stopPropagation();
  host.append(dialog);dialog.showModal();
  let busy=false;
  const valid=()=>dialog.open && current() && !editor.isDestroyed;
  const run=async work=>{
    if(busy || !valid())return;
    busy=true;output.textContent='Working…';
    try {await work();if(valid())output.textContent='';}
    catch(error){if(valid())output.textContent=error.message;}
    finally{busy=false;}
  };
  const refresh=async()=>{
    const items=draft.id?await load():[];
    if(!valid())return;
    threads.replaceChildren();
    if(!items.length) threads.textContent='No reviews yet.';
    for(const item of items) {
      const article=document.createElement('article');
      const text=(tag,value)=>{const el=document.createElement(tag);el.textContent=value;article.append(el);};
      const action=(title,fn)=>{
        const b=document.createElement('button');b.type='button';b.textContent=title;
        b.onclick=()=>run(fn);article.append(b);
      };
      const target=item.targetAnchor;
      text('strong',[item.createdByDisplayName,item.title,item.status].filter(Boolean).join(' · '));
      if(target?.label)text('blockquote',target.label);
      text('p',item.body);
      for(const reply of item.replies)text('p',[reply.createdByDisplayName,reply.body].filter(Boolean).join(' · '));
      const range=locate(editor,target);
      if(range) action('Show text',()=>{dialog.close();editor.chain().focus().setTextSelection(range).scrollIntoView().run();});
      if(item.status==='open') {
        const resolve=async resolution=>{
          await request('threads',{threadID:item.id,expectedVersion:item.version,status:'resolved',resolution});
          await refresh();
        };
        if(allowed('project.review.resolve')) {
          if(target?.anchorKind==='report-suggestion' && range && allowed('project.edit')) action('Accept edit',async()=>{
            const latest=locate(editor,target);
            if(!latest)throw Error('The passage has changed. Review the current text.');
            const {state,view}=editor;
            const change=state.tr.insertText(item.body,latest.from,latest.to);
            view.dispatch(change);
            if(!editor.state.doc.eq(change.doc))throw Error('This replacement exceeds the text limit.');
            if(!await save())throw Error('Save the report before resolving this suggestion.');
            if(valid())await resolve('Accepted suggestion');
          });
          action(target?.anchorKind==='report-suggestion'?'Dismiss suggestion':'Resolve',()=>resolve('Closed after review'));
        }
        if(allowed('project.review.comment')) {
          const reply=document.createElement('textarea');reply.placeholder='Reply';reply.maxLength=2000;
          reply.setAttribute('aria-label','Reply to '+item.title);article.append(reply);
          action('Post reply',async()=>{if(reply.value.trim()){await request('comments',{threadID:item.id,body:reply.value});await refresh();}});
        }
      }
      threads.append(article);
    }
  };
  find('form').onsubmit=event=>{
    event.preventDefault();
    run(async()=>{
      if(!field.value.trim())throw Error('Enter a message.');
      if(!draft.id && !await save())throw Error('Save the draft before adding a review.');
      if(!valid())return;
      const suggestion=kind.selectedIndex===1;
      await request('threads',{targetKind:'reportDraft',targetID:draft.id,title:suggestion?'Suggested edit':'Report comment',
        body:field.value,targetAnchor:anchor?{...anchor,anchorKind:suggestion?'report-suggestion':'report-comment'}:null});
      field.value='';await refresh();
    });
  };
  void run(refresh);
}
