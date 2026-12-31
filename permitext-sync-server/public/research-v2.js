import {photoComposer, photoStrip} from "./assistant-photos.js?v=1";
import {attachResearchQuestionRail, attachResearchHistoryTitleScroll} from "./research-question-rail.js?v=9";
import {revealResearchAnswer} from "./research-answer-reveal.js?v=1";
import {researchInlineRuns} from "./research-inline-format.js?v=1";
import {researchAnswerBlocks} from './research-answer-blocks.js?v=1';
// A small view with injected workspace/Reader adapters. No provider calls or
// evidence selection policy live in the presentation module.
const node = (tag, className = '', text = '') => {
  const el = document.createElement(tag); el.className = className; el.textContent = text; return el;
};
const action = (label, callback, className = '') => {
  const el = node('button', className, label); el.type = 'button'; el.addEventListener('click', callback); return el;
};
export const passageChipLabel = source => `${source.codePrefix || source.codeBook || 'Code'} § ${source.sectionNumber || source.sectionID} · ${String(source.codeEdition || source.edition || source.codeSource?.editionLabel || source.codeVersion || '').match(/(?:19|20)\d{2}/)?.[0] || 'Edition unavailable'}`;

export function researchSourceHeading(source){
  const clean=value=>String(value||'').replace(/\s+/g,' ').trim();
  const number=clean(source.sectionNumber);
  const escaped=number.replace(/[.*+?^${}()|[\]\\]/g,'\\$&');
  const prefix=number?new RegExp(`^${escaped}(?=\\s|[A-Za-z]|[.:](?:\\s|$))\\.?\\s*`):null;
  const strip=value=>{let text=clean(value);for(let i=0;prefix&&i<2&&prefix.test(text);i++)text=text.replace(prefix,'');return text;};
  const explicit=source.sectionTitle||source.title;
  if(explicit)return strip(explicit);
  const original=clean(source.passageText||source.selectedText||source.text);
  if(!prefix?.test(original))return '';
  const text=strip(original),match=/^([^.!?]{3,140}[.!?])(?=\s|[A-Z]|$)/.exec(text);
  // Old immutable snapshots have no title field. Only recognize a short
  // numbered heading already present in the quote, never label a rule as one.
  return match&&!/\b(?:shall|must|may|means|is|are)\b/i.test(match[1])?match[1].trim():'';
}

export {researchDiscoveryQuery} from './research-discovery-query.js?v=3';

export const researchAnswerText = message => message.answer?.answerText || [message.answer?.conclusion, message.answer?.explanation].filter(Boolean).join('\n\n') || message.failure?.message || 'This answer did not complete.';

export function researchAnswerTiming(message,{locale,timeZone}={}){
  const date=message.createdAt?new Date(message.createdAt):null;
  const validDate=date&&Number.isFinite(date.getTime());
  const milliseconds=message.answer?.delivery?.generationMilliseconds;
  const hasDuration=typeof milliseconds==='number'&&Number.isFinite(milliseconds)&&milliseconds>=0;
  if(!validDate&&!hasDuration)return null;
  const zone=timeZone?{timeZone}:{};
  const seconds=hasDuration?Math.round(milliseconds/100)/10:null;
  const rounded=hasDuration?Math.round(milliseconds/1000):null;
  const duration=hasDuration?(seconds<1?'<1s':seconds<60?`${seconds}s`:`${Math.floor(rounded/60)}m${rounded%60?` ${rounded%60}s`:''}`):'';
  const fullDate=validDate?date.toLocaleString(locale,{dateStyle:'medium',timeStyle:'long',...zone}):'';
  return {dateTime:validDate?date.toISOString():'',clock:validDate?date.toLocaleTimeString(locale,{hour:'numeric',minute:'2-digit',...zone}):'',duration,
    description:[fullDate,hasDuration?`Answer prepared in ${seconds} seconds`:''].filter(Boolean).join(' · ')};
}

export function researchV2RetryContext(previous,next,requestID){
  const identity=sources=>JSON.stringify((sources||[]).map(s=>[s.id,s.codeVersion,s.selectedText]));
  if(!next||previous.id!==next.id||Number(previous.evidenceSetVersion||1)!==Number(next.evidenceSetVersion||1)||
    Number(previous.contextRevision||0)!==Number(next.contextRevision||0)||identity(previous.sources)!==identity(next.sources))return previous;
  const before=previous.messages||[],after=next.messages||[];
  if(!before.every((m,i)=>after[i]?.id===m.id))return previous;
  const added=after.slice(before.length);
  return added.length&&added.every(m=>m.role==='user'&&m.failure&&(m.requestID||m.researchRequestID)===requestID)?next:previous;
}

export function createResearchV2View(options) {
  let disposed=false;
  const { conversation, history = [], initialDraft = '', onDraft, onOpen, onSend,
    onFind, onReview, onInclude, onRemove, onSnapshot,
    isCurrent: contextIsCurrent = () => true, onStatus } = options;
  const isCurrent=()=>!disposed&&contextIsCurrent();
  const presentation=options.presentation;
  const root=presentation?.root || node('section','research-v2');root.setAttribute('aria-label','Research');
  const historyTitles=attachResearchHistoryTitleScroll({root});
  const rail=node('aside','rv2-rail');rail.setAttribute('aria-label','Research history');
  const list=node('div','rv2-questions');
  const historyRecords=[];
  if(options.historyManagement)rail.addEventListener("keydown",options.historyManagement.handleKeyDown);
  const knownQuestions=new Set();
  const historyLocked=()=>Boolean(more?.disabled || rail.querySelector('.rv2-rename-form, .is-history-selecting, [aria-haspopup="menu"][aria-expanded="true"], [aria-busy="true"]'));
  function renderHistory(){
    const scroll=rail.scrollTop;
    list.replaceChildren();
    const groups=options.historyGroups?.(historyRecords)||[{conversations:historyRecords}];
    for(const group of groups){
      const section=node('section','rv2-history-group');
      if(group.label){section.setAttribute('aria-label',group.label);section.append(node('h3','rv2-history-group-label',group.label));}
      const rows=node('ul','rv2-question-group-list');
      for(const item of group.conversations){
        const li=node('li','rv2-question-row');
        const title=options.historyTitle?.(item)||item.title||item.starterQuestion||'New question';
        const open=action('',()=>{if(!options.historyManagement?.selectConversation(item.id))onOpen(item.id);},'rv2-question-link');
        open.dataset.conversationId=item.id;
        const titleClip=node('span','rv2-question-title');
        titleClip.append(node('span','rv2-question-title-text',title));
        open.append(titleClip);open.title=item.starterQuestion||title;
        if(item.id===conversation?.id)open.setAttribute('aria-current','page');
        const rename=()=>{
          const form=node('form','rv2-rename-form');
          const input=node('input','rv2-rename-input');input.type='text';input.maxLength=120;input.value=title;input.setAttribute('aria-label','Research conversation name');
          const save=action('Save',null),cancel=action('Cancel',()=>renderHistory());save.type='submit';
          const message=node('span','rv2-rename-status');message.setAttribute('role','status');
          form.append(input,save,cancel,message);li.replaceChildren(form);li.classList.add?.('is-renaming');input.focus();
          form.addEventListener('keydown',event=>{if(event.key==='Escape'){event.preventDefault();event.stopPropagation();renderHistory();}});
          form.addEventListener('submit',async event=>{
            event.preventDefault();if(!isCurrent()||!root.isConnected)return;
            const next=input.value.replace(/\s+/g,' ').trim();
            if(!next){message.textContent='Enter a conversation name.';return;}
            input.disabled=save.disabled=cancel.disabled=true;message.textContent='Saving…';
            try{
              const updated=await options.onRename(item,next);
              if(!isCurrent()||!root.isConnected||!updated)return;
              Object.assign(item,updated);renderHistory();
            }catch(error){if(isCurrent()&&root.isConnected)message.textContent=error.message||'The name could not be saved.';}
            finally{input.disabled=save.disabled=cancel.disabled=false;}
          });
        };
        const pin=async()=>{
          if(busy||!isCurrent()||!root.isConnected)return;
          try{const updated=await options.onPin(item,item.isPinned!==true);
            if(isCurrent()&&root.isConnected&&updated){Object.assign(item,updated);renderHistory();}
          }catch(error){if(isCurrent()&&root.isConnected)notice(error.message||'The pin could not be updated.',true);}
        };
        li.append(open);rows.append(li);
        options.historyManagement?.bindRow(li,open,item,title,{...(options.onRename?{onRename:rename}:{}),...(options.onPin?{onPin:pin}:{})});
      }
      section.append(rows);list.append(section);
    }
    options.historyManagement?.setConversations(historyRecords);
    if(!historyRecords.length)list.append(node('p','rv2-empty-history','Your questions will appear here.'));
    rail.scrollTop=scroll;
    historyTitles.refresh();
  }
  function appendQuestions(items){items.forEach(item=>{
    if(knownQuestions.has(item.id))return;knownQuestions.add(item.id);historyRecords.push(item);
  });renderHistory();}
  appendQuestions(history);
  const newChat = options.onNew ? action('New Chat +',async()=>{
    if(includeBusy||operationPending()||!isCurrent()||!root.isConnected)return;
    // Lock synchronously so a second click cannot launch another chat
    // while this one mounts.
    chatTransitionPending=true;update();
    try{await options.onNew({answerPending:busy});}
    catch(error){if(isCurrent()&&root.isConnected)notice(error.message||'Could not start Research',true);}
    finally{chatTransitionPending=false;if(isCurrent()&&root.isConnected)update();}
  },'rv2-new-chat') : null;
  const historyHeader=node('header','rv2-rail-header');
  const historyTitle=node('h3','rv2-rail-title');
  const historyToggle=action('Chats',null,'rv2-history-toggle');
  historyTitle.append(historyToggle);
  historyHeader.append(historyTitle);
  rail.append(historyHeader);
  const historyToolbar=options.historyManagement?.toolbar;
  if(newChat||historyToolbar){
    const historyActions=node('div','rv2-history-actions');
    if(newChat)historyActions.append(newChat);
    if(historyToolbar)historyActions.append(historyToolbar);
    rail.append(historyActions);
  }
  if(options.historyManagement)rail.append(options.historyManagement.element);
  rail.append(list);
  const more=options.onLoadMore ? action('More questions',async()=>{more.disabled=true;try{const page=await options.onLoadMore();if(!isCurrent()||!root.isConnected)return;appendQuestions(page.conversations||[]);more.hidden=!page.hasMore;}catch(error){notice(error.message,true);}finally{more.disabled=false;}},'rv2-text-action') : null;
  if(more){more.hidden=!options.hasMore;rail.append(more);}
  const checkHistory=explicit=>{
    if(isCurrent()&&root.isConnected&&!historyLocked())options.onCheckHistory?.(explicit);
  };
  rail.addEventListener('pointerenter',()=>{if(!historyCollapsed)checkHistory(false);});
  const divider=node('div','rv2-rail-divider');
  let historyCollapsed;
  const questionRail=attachResearchQuestionRail({root,divider,toggle:historyToggle,widthStore:options.railWidthStore,
    collapsedStore:options.railCollapsedStore,onCollapse:collapsed=>{
      if(historyCollapsed===collapsed)return;
      const initial=historyCollapsed===undefined;
      historyCollapsed=collapsed;
      options.onHistoryRailChange?.(!collapsed,{initial});
      if(!initial&&!collapsed)checkHistory(true);
    }});
  const chat=presentation?.chat || node('section','rv2-chat');chat.setAttribute('aria-label','Questions and answers');
  const mobileHistory=action('Questions',()=>{const expanded=root.classList.toggle('rv2-show-history');mobileHistory.setAttribute('aria-expanded',String(expanded));if(expanded)checkHistory(true);},'rv2-mobile-history');
  mobileHistory.setAttribute('aria-expanded','false');
  let thread=node('div','rv2-thread');thread.setAttribute('aria-label','Conversation');
  const status=node('p','rv2-status');status.setAttribute('role','status');status.setAttribute('aria-live','polite');status.hidden=true;
  let busy=false,controller=null,generation=0,lastRequest=options.requestStore?.read() || null,includeBusy=false,pendingTurn=null,revealBusy=false,revealEntry=null,revealController=null,chatTransitionPending=false;
  const revealTokens=[];
  function notice(text,error=false){if(disposed)return;status.hidden=!text;status.textContent=text;status.classList.toggle('is-error',error);onStatus?.(text);}
  function valid(attempt){return attempt===generation&&isCurrent()&&root.isConnected;}
  function paragraphText(parent,text,message,{reveal=false}={}){
    const appendText = (target,value) => {
      if (!reveal) { target.append(document.createTextNode(value)); return; }
      for (const part of value.split(/(\s+)/).filter(Boolean)) {
        if (/^\s+$/.test(part)) target.append(document.createTextNode(part));
        else { const word=node('span','rv2-reveal-token',part);target.append(word);revealTokens.push(word); }
      }
    };
    for (const run of researchInlineRuns(text)) {
      let target = parent;
      for (const [style,tag] of [['bold','strong'],['italic','em'],['code','code']]) {
        if (run[style]) {const wrapper=node(tag);target.append(wrapper);target=wrapper;}
      }
      if (run.code) {appendText(target,run.text);continue;}
      const expression=/\[(S[1-9]\d*)\]/g;let offset=0;
      for(const match of run.text.matchAll(expression)){
        appendText(target,run.text.slice(offset,match.index));
        const cite=action(match[0],()=>void showCitation(message,match[1]),'rv2-citation');cite.setAttribute('aria-label',`Open citation ${match[1]}`);if(reveal){cite.classList.add('rv2-reveal-token');revealTokens.push(cite);}target.append(cite);offset=match.index+match[0].length;
      }
      appendText(target,run.text.slice(offset));
    }
  }
  function answerBlocks(parent,blocks,message,reveal){
    for(const block of blocks){
      if(block.type==='paragraph'){
        const p=node('p');paragraphText(p,block.text,message,{reveal});parent.append(p);continue;
      }
      const list=node(block.ordered?'ol':'ul','rv2-answer-list');
      const start=block.items[0].number;
      if(block.ordered&&start!==1)list.setAttribute('start',String(start));
      const repeated=block.ordered&&block.items.every(item=>item.number===start);
      block.items.forEach(item=>{
        const li=node('li');
        if(block.ordered&&!repeated)li.setAttribute('value',String(item.number));
        answerBlocks(li,item.blocks,message,reveal);list.append(li);
      });
      parent.append(list);
    }
  }
  const messages=conversation?.messages||[];
  const lastQuestion = messages.findLast(message => message.role === 'user');
  const exchanges = new Map();
  let exchange;
  let latestEditButton;
  if(!messages.length){
    const welcome=node('div','rv2-welcome');welcome.append(node('h3','','What are you researching?'),node('p','','Ask a question, attach images or add a passage from Reader.'));
    thread.append(welcome);
  }
  messages.forEach(message=>{
    if(message.role==='user'){
      const bubble=node('div','rv2-user',message.question||'');bubble.setAttribute('aria-label','Your question');thread.append(bubble);
      if (message.imageAttachments?.length) bubble.append(photoStrip(message.imageAttachments));
      exchange=[bubble];
      exchanges.set(message,exchange);
      if (options.canEditLatestQuestion && message === lastQuestion && message.id) {
        latestEditButton = action('Edit', () => {
          if (busy || includeBusy || revealBusy || operationPending()) return;
          latestEditButton.hidden = true;
          const editor = node('form', 'rv2-edit-question');
          const revised = node('textarea');
          revised.setAttribute('aria-label', 'Edit last question');
          revised.rows = 3;
          revised.maxLength = 2000;
          revised.value = lastRequest?.editQuestionID === message.id ? lastRequest.question : message.question || '';
          const controls = node('div', 'rv2-question-edit-actions');
          const submit = node('button', 'rv2-text-action', 'Update answer');
          submit.type = 'submit';
          const close = () => { editor.remove(); latestEditButton.hidden = false; };
          const cancelEdit = action('Cancel', () => { close(); latestEditButton.focus(); }, 'rv2-text-action');
          const validate = () => {
            const value = revised.value.trim();
            submit.disabled = value.length < 3 || value === message.question.trim();
          };
          revised.addEventListener('input', validate);
          editor.addEventListener('submit', async event => {
            event.preventDefault();
            if (submit.disabled || busy || includeBusy || revealBusy || operationPending()) return;
            editor.hidden = true;
            const completed = await sendQuestion({submittedDraft:revised.value,editQuestionID:message.id});
            if (!isCurrent()) return;
            if (completed) close();
            else { editor.hidden = false; revised.focus(); }
          });
          controls.append(cancelEdit, submit);
          editor.append(revised, controls);
          thread.insertBefore(editor, latestEditButton.nextSibling);
          validate();
          revised.focus();
        }, 'rv2-text-action rv2-edit-latest');
        latestEditButton.setAttribute('aria-label', 'Edit last question');
        thread.append(latestEditButton);
        exchange.push(latestEditButton);
      }
      if(message.failure){const failure=node('div','rv2-answer');
        failure.append(node('p','',message.failure.status==='cancelled'?'Stopped.':message.failure.message||'This question did not complete.'));
        const sameContext=Number(message.contextRevision||0)===Number(conversation.contextRevision||0);
        failure.append(action(sameContext?'Retry question':'Ask again',()=>{
          if(busy||includeBusy||revealBusy||operationPending())return;
          const question=(message.question||'').trim();
          lastRequest={question,requestID:sameContext&&(message.requestID||message.researchRequestID)||crypto.randomUUID(),
            startedAt:new Date().toISOString(),preserveDraft:true};
          void sendQuestion({submittedDraft:question,retry:sameContext?message:null,images:message.imageAttachments || []});
        },'rv2-text-action'));
        thread.append(failure);
        exchange.push(failure);
      }
    }else if(message.role==='assistant'){
      const bubble=node('article','rv2-answer');bubble.setAttribute('aria-label','Research answer');
      bubble.dataset.messageId=message.id || '';
      const text=researchAnswerText(message);
      answerBlocks(bubble,researchAnswerBlocks(text),message,Boolean(options.revealAnswerID&&message.id===options.revealAnswerID));
      const gapLists=[['Sources still needed',message.answer?.additionalEvidenceNeeded],['Project facts still needed',message.answer?.missingFacts]];
      if(gapLists.some(([,items])=>Array.isArray(items)&&items.some(item=>typeof item==='string'&&item.trim()))){
        const gaps=node('div','rv2-answer-gaps');gaps.setAttribute('aria-label','Unresolved information');
        const originalQuestion=message.question||messages[messages.indexOf(message)-1]?.question||'';
        for(const [label,items] of gapLists){
          const unique=[...new Set((Array.isArray(items)?items:[]).filter(item=>typeof item==='string'&&item.trim()))];
          if(!unique.length)continue;gaps.append(node('h4','',label));const list=node('ul');
          for(const item of unique){const li=node('li');paragraphText(li,item,message);
            const source=label==='Sources still needed';
            if(source&&onFind){const find=action('Find source',()=>void findPassages(originalQuestion,{focus:item}),'rv2-text-action');find.setAttribute('aria-label',`Find source: ${item}`);li.append(find);}
            if(!source){const respond=action('Add fact',()=>showFactEntry(item,originalQuestion),'rv2-text-action');respond.setAttribute('aria-label',`Add fact: ${item}`);li.append(respond);}
            list.append(li);
          }gaps.append(list);
        }
        bubble.append(gaps);
      }
      const references=message.answer?.referenceLookup?.added || [];
      if(references.length){
        const added=node('div','rv2-reference-sources');added.setAttribute('aria-label','Automatically retrieved references');
        added.append(node('p','rv2-detail-caption','References added from the same codebook and edition'));
        for(const reference of references){
          const label=`${reference.label} · ${String(reference.codeEdition || '').match(/(?:19|20)\d{2}/)?.[0] || reference.codeEdition}`;
          added.append(action(label,()=>void showCitation(message,reference.citationID),'rv2-text-action'));
        }
        bubble.append(added);
      }
      const footer=node('div','rv2-answer-footer');
      if(message.answer?.verification?.pass!==true &&
        (message.answer?.verification?.status==='failed' || message.answer?.authorityStatus==='incomplete')){
        footer.append(node('span','','Incomplete'));
      }
      footer.append(action('Sources used',()=>void showSnapshot(message),'rv2-text-action'));
      const actions=options.renderAnswerActions?.(message);
      if(actions) footer.append(actions);
      bubble.append(footer);
      const entry=node('div','rv2-answer-entry');entry.dataset.answerId=message.id||'';entry.append(bubble);
      if(options.revealAnswerID&&message.id===options.revealAnswerID){
        revealEntry=entry;revealBusy=true;entry.setAttribute('aria-live','polite');entry.setAttribute('aria-atomic','true');
      }
      const timing=researchAnswerTiming(message);
      if(timing){
        const stamp=node('div','rv2-answer-time');stamp.title=timing.description;stamp.setAttribute('aria-label',timing.description);
        if(timing.clock){const clock=node('time','',timing.clock);clock.setAttribute('datetime',timing.dateTime);stamp.append(clock);}
        if(timing.clock&&timing.duration){const separator=node('span','','·');separator.setAttribute('aria-hidden','true');stamp.append(separator);}
        if(timing.duration)stamp.append(node('span','rv2-answer-duration',timing.duration));
        entry.append(stamp);
      }
      thread.append(entry);
      exchange?.push(entry);
    }
  });
  const composer=node('form','rv2-composer');composer.setAttribute('aria-label','Research message');
  const chips=node('div','rv2-chips');chips.setAttribute('aria-label','Passages attached to this conversation');
  const passageSources=(conversation?.sources||[]).filter(source=>source.kind==='selection'&&source.selectedText);
  const passageControls=[];
  passageSources.forEach(source=>{
    const attachment=node('span','rv2-passage-attachment');
    const chip=action(passageChipLabel(source),()=>showPassage(source),'rv2-passage-chip');
    const remove=action('',()=>void removePassage(source),'rv2-passage-remove');
    remove.setAttribute('aria-label',`Remove ${passageChipLabel(source)} from next question`);
    remove.title='Remove passage from future questions';
    remove.innerHTML='<svg aria-hidden="true" focusable="false" data-lucide-icon="x" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="m18 6-12 12M6 6l12 12"/></svg>';
    passageControls.push(chip,remove);attachment.append(chip,remove);chips.append(attachment);
  });
  const input=node('textarea','rv2-input');input.setAttribute('aria-label','Research question');input.dataset.researchDraftKey=options.draftKey||'';input.placeholder='Message';input.rows=1;input.maxLength=2000;input.value=lastRequest?.stopped && initialDraft.trim()===lastRequest.question?'':initialDraft;
  let measuredDraft=null,measuredWidth=0,composerResize=null;
  const resizeInput=()=>{
    const width=input.clientWidth;
    if(disposed||!width||width===measuredWidth&&input.value===measuredDraft)return;
    measuredWidth=width;measuredDraft=input.value;
    input.style.height='auto';
    input.style.height=`${input.scrollHeight}px`;
  };
  input.addEventListener('input',()=>{lastRequest=null;onDraft(input.value);update();});
  const controls=node('div','rv2-composer-controls');
  const send=action('↑',()=>void sendQuestion(),'rv2-send');send.setAttribute('aria-label','Send question');
  const cancel=action('Stop', () => {
    if (!controller || controller.signal.aborted) return;
    if (!lastRequest.editQuestionID) {
      lastRequest = {...lastRequest, stopped:true};
      options.requestStore?.write(lastRequest);
      if (!lastRequest.preserveDraft) onDraft('');
    }
    const status = pendingTurn?.querySelector('.rv2-turn-status');
    if (status) status.textContent = 'Stopping…';
    controller.abort('assistant-stop');
    update();
  },'rv2-text-action');cancel.hidden=true;
  controls.append(cancel,send);composer.append(chips,input,controls);
  const attachments = options.photoDraft && photoComposer({
    composer,input,initial:options.photoDraft.read(),notice,update,current:()=>isCurrent() && composer.isConnected,
    change:photos=>{lastRequest=null;options.photoDraft.write(photos);}
  });
  composer.addEventListener('click',event=>{
    if(event.target===composer||event.target===controls)input.focus({preventScroll:true});
  });
  const projectContext = options.renderProjectContext?.(composer);
  const operationStatus=node('p','rv2-status');operationStatus.setAttribute('role','status');operationStatus.hidden=true;
  const detail=node('section','rv2-detail');detail.hidden=true;detail.setAttribute('aria-label','Passage details');
  const detailBody=node('div','rv2-detail-body');
  const closeDetail=action('Close',()=>{detail.hidden=true;thread.hidden=false;},'rv2-text-action');detail.append(closeDetail,detailBody);
  const retainedSources=conversation?.id&&presentation?.sources?.conversationID===conversation.id?presentation.sources:null;
  let sourcesMessage=messages.find(message=>message.id&&message.id===retainedSources?.messageID)||null;
  let sourcesSnapshot=sourcesMessage?retainedSources?.snapshot:null;
  let sourcesExpanded=Boolean(retainedSources?.expanded),sourcesGeneration=0;
  let selectedCitationID=retainedSources?.selectedCitationID||'',sourcesRequest=null,sourceFocusAnimation=null;
  const sourceRows=new Map();
  const sourcesRail=node('aside','rv2-sources-rail');sourcesRail.setAttribute('aria-label','Answer sources');
  const sourcesHeader=node('header','rv2-rail-header rv2-sources-header');
  const sourcesTitle=node('h3','rv2-rail-title');
  const sourcesBody=node('div','rv2-sources-body');
  sourcesBody.setAttribute('aria-live','polite');
  const sourcesToggle=action('Sources',()=>{
    if(sourcesExpanded){setSourcesExpanded(false);return;}
    if(!sourcesSnapshot){const message=sourcesMessage||messages.filter(message=>message.role==='assistant'&&message.answer).at(-1);if(message&&onSnapshot){void showSnapshot(message);return;}}
    setSourcesExpanded(true);
  },'rv2-sources-toggle');
  sourcesTitle.append(sourcesToggle);
  sourcesHeader.append(sourcesTitle);sourcesRail.append(sourcesHeader,sourcesBody);
  function syncSourcesRail(){
    root.classList.toggle('has-sources',sourcesExpanded);
    sourcesRail.classList.toggle('is-collapsed',!sourcesExpanded);
    sourcesBody.inert=!sourcesExpanded;
    sourcesToggle.setAttribute('aria-expanded',String(sourcesExpanded));
  }
  function setSourcesExpanded(expanded){
    const changed=sourcesExpanded!==expanded;
    sourcesExpanded=expanded;
    if(!expanded){sourcesGeneration++;sourceFocusAnimation?.cancel();}
    syncSourcesRail();
    if(changed)options.onSourcesRailChange?.(sourcesExpanded,sourcesRail);
  }
  const operationPending=()=>chatTransitionPending||Boolean(options.operationGate?.status());
  function update(){if(disposed)return;resizeInput();const pending=operationPending();input.disabled=busy||chatTransitionPending||Boolean(options.operationGate?.blocksInput?.());send.disabled=attachments?.processing||busy||includeBusy||revealBusy||pending||!input.value.trim();cancel.hidden=!busy;root.setAttribute('aria-busy',String(busy||includeBusy||revealBusy||pending));
    attachments?.sync(input.disabled||includeBusy||revealBusy||pending,busy && !lastRequest?.preserveDraft && !lastRequest?.editQuestionID);
    if(newChat)newChat.disabled=includeBusy||pending;
    if(latestEditButton)latestEditButton.disabled=busy||includeBusy||revealBusy||pending;
    cancel.disabled=Boolean(controller?.signal.aborted);
    passageControls.forEach(button=>{button.disabled=busy||includeBusy||revealBusy||pending;});
    operationStatus.textContent=chatTransitionPending?'Starting new chat…':options.operationGate?.status() || '';operationStatus.hidden=!pending;
    projectContext?.querySelectorAll('button').forEach(button=>{button.disabled=busy||includeBusy||revealBusy||pending;});}
  const stopObservingOperations=options.operationGate?.subscribe(update);
  function showDetail(){thread.hidden=true;detail.hidden=false;detailBody.replaceChildren();return detailBody;}
  function showFactEntry(fact,question){
    if(busy||includeBusy)return;const attempt=++generation,content=showDetail();
    content.append(node('h3','','Add a project fact'),node('p','',fact));
    const response=node('textarea','rv2-fact-input');response.setAttribute('aria-label','Your response to the missing fact');response.rows=3;response.maxLength=1500;
    content.append(response,node('p','rv2-detail-caption','State what you know, including any uncertainty. Your response will be added to the message draft.'));
    content.append(action('Add to draft',()=>{
      if(!valid(attempt)||busy||includeBusy)return;
      if(!response.value.trim()){notice('Enter your response before adding it to the draft.');return;}
      const addition=[question?`Regarding the earlier question: ${question}`:'',`Requested fact: ${fact}`,`My response: ${response.value.trim()}`].filter(Boolean).join('\n');
      const draft=[input.value.trim(),addition].filter(Boolean).join('\n\n');
      if(draft.length>input.maxLength){notice('This would exceed the message limit. Shorten the draft or your response; both are retained.',true);return;}
      input.value=draft;lastRequest=null;onDraft(draft);detail.hidden=true;thread.hidden=false;update();notice('Fact added to your draft. Send the message when ready.');input.focus({preventScroll:true});
    },'rv2-text-action'));response.focus({preventScroll:true});
  }
  async function removePassage(source){
    if(disposed||busy||includeBusy||revealBusy||operationPending()||!isCurrent()||!root.isConnected)return;
    includeBusy=true;update();
    try{await onRemove(source);if(!disposed&&isCurrent()){detail.hidden=true;thread.hidden=false;}}
    catch(error){if(!disposed&&isCurrent())notice(error.message||'The passage could not be removed.',true);}
    finally{includeBusy=false;update();}
  }
  function showPassage(source){const content=showDetail();content.append(node('h3','',passageChipLabel(source)),node('p','rv2-source-text',source.selectedText));
    content.append(action('Open in Reader',()=>void options.onOpenReader(source),'rv2-text-action'));
    content.append(action('Remove from next question',()=>void removePassage(source),'rv2-text-action'));
  }
  function snapshotRow(label,preview,className='',sourceHeading=''){
    const row=node('details',`rv2-snapshot-row ${className}`.trim());row.open=false;
    const summary=node('summary'),heading=node('span','rv2-snapshot-label',label);
    const text=node('span','rv2-snapshot-summary');
    if(sourceHeading){row.classList.add?.('has-source-heading');text.append(node('span','rv2-source-heading',sourceHeading));}
    text.append(heading);
    if(preview&&!sourceHeading)text.append(node('span','rv2-snapshot-preview',preview));
    summary.append(text);
    const body=node('div','rv2-snapshot-body');row.append(summary,body);
    return {row,body,summary};
  }
  function snapshotPreview(value){
    const text=String(value || '').replace(/\s+/g,' ').trim();
    return text.length>110?`${text.slice(0,109)}…`:text;
  }
  function renderSnapshot(saved,message){
      const content=sourcesBody;content.replaceChildren();sourceRows.clear();
      const index=messages.indexOf(message),question=messages.slice(0,index).reverse().find(item=>item.role==='user')?.question;
      if(question){const caption=node('p','rv2-sources-question',question);caption.title=question;content.append(caption);}
      const sources=Array.isArray(saved)?saved:saved.sources||[];
      const snapshot=saved.projectContextSnapshot,information=snapshot?.projectInformation;
      if(information){
        const facts=information.facts||[];
        const preview=[snapshotPreview(information.address || information.description),facts.length?`${facts.length} ${facts.length===1?'fact':'facts'}`:''].filter(Boolean).join(' · ');
        const {row,body:context}=snapshotRow('Project context',preview,'rv2-project-snapshot');
        const capturedAt=snapshot.capturedAt||information.capturedAt||snapshot.reviewedAt||information.reviewedAt;
        if(capturedAt)context.append(node('p','rv2-detail-caption',`Captured ${new Date(capturedAt).toLocaleString()}`));
        if(information.address)context.append(node('p','rv2-source-text',information.address));
        if(information.description)context.append(node('p','rv2-source-text',information.description));
        for(const fact of facts)context.append(node('p','rv2-source-text',typeof fact==='string'?fact:JSON.stringify(fact)));
        content.append(row);
      }
      const sourceList=node('ol','rv2-snapshot-list');sourceList.setAttribute('role','list');sourceList.setAttribute('aria-label','Code sources');
      sources.forEach((source,index)=>{
        const text=source.passageText||source.selectedText||source.text||'';
        const automatic=source.provenance?.origin==='permitext_cross_reference';
        const preview=[automatic?'Automatically retrieved':'',snapshotPreview(text)].filter(Boolean).join(' · ');
        const citationID=`S${index+1}`;
        const {row,body,summary}=snapshotRow(`${index+1}. ${passageChipLabel(source)}`,preview,'',researchSourceHeading(source));
        row.dataset.citationId=citationID;
        row.open=selectedCitationID===citationID;
        if(row.open)row.setAttribute('data-citation-active','true');
        sourceRows.set(citationID,{row,summary});
        body.append(action('Open in Reader',()=>void options.onOpenReader(source),'rv2-text-action rv2-source-open'));
        if(automatic)body.append(node('p','rv2-detail-caption',source.provenance.retrievalReason || 'Automatically retrieved explicit reference'));
        body.append(node('p','rv2-source-text',text));
        const item=node('li');item.append(row);sourceList.append(item);
      });
      if(sources.length)content.append(sourceList);
      if(!sources.length&&!information)content.append(node('p','rv2-detail-caption','No saved sources were recorded for this answer.'));
  }
  function showCitation(message,citationID){
    if(!/^S[1-9]\d*$/.test(citationID||''))return;
    return showSnapshot(message,{citationID});
  }
  function revealCitation(message,citationID,attempt){
    const target=sourceRows.get(citationID);
    sourcesBody.querySelector('.rv2-citation-missing')?.remove();
    if(!target){
      selectedCitationID='';sourceFocusAnimation?.cancel();
      for(const {row} of sourceRows.values())row.removeAttribute('data-citation-active');
      sourcesBody.append(node('p','rv2-status is-error rv2-citation-missing',`Source [${citationID}] is unavailable in this answer’s saved sources.`));
      return;
    }
    selectedCitationID=citationID;
    for(const {row} of sourceRows.values())row.removeAttribute('data-citation-active');
    target.row.open=true;target.row.setAttribute('data-citation-active','true');
    requestAnimationFrame(()=>{
      if(attempt!==sourcesGeneration||!sourcesExpanded||!isCurrent()||!root.isConnected||sourcesMessage!==message||sourceRows.get(citationID)!==target)return;
      target.summary.focus({preventScroll:true});
      const reduced=typeof matchMedia==='function'&&matchMedia('(prefers-reduced-motion: reduce)').matches;
      // Scroll this panel only. The question and draft keep their positions.
      sourcesBody.scrollTo({top:Math.max(0,sourcesBody.scrollTop+target.row.getBoundingClientRect().top-sourcesBody.getBoundingClientRect().top-12),behavior:reduced?'auto':'smooth'});
      sourceFocusAnimation?.cancel();
      if(!reduced)sourceFocusAnimation=target.row.animate?.([
        {backgroundColor:'color-mix(in srgb, var(--text-link) 18%, transparent)'},
        {backgroundColor:'transparent'}
      ],{duration:1800,easing:'ease-out'});
    });
  }
  async function showSnapshot(message,{citationID=''}={}){
    if(!isCurrent())return;
    const sameMessage=sourcesMessage===message;
    const attempt=++sourcesGeneration;
    if(!sameMessage){
      sourcesMessage=message;sourcesSnapshot=null;selectedCitationID='';sourceRows.clear();
      sourceFocusAnimation?.cancel();
    }
    setSourcesExpanded(true);
    const current=()=>attempt===sourcesGeneration&&isCurrent()&&root.isConnected;
    if(!sourcesSnapshot){
      sourcesBody.replaceChildren(node('p','rv2-detail-caption','Loading sources…'));
      const request=sourcesRequest?.message===message?sourcesRequest:
        {message,promise:Promise.resolve().then(()=>{
          if(!onSnapshot)throw new Error('Saved sources for this answer are unavailable.');
          return onSnapshot(message);
        })};
      sourcesRequest=request;
      try{
        const saved=await request.promise;if(!current())return;
        sourcesSnapshot=saved;renderSnapshot(saved,message);sourcesBody.scrollTop=0;
      }catch(error){
        if(!current())return;
        sourcesBody.replaceChildren(node('p','rv2-status is-error',error.message||'The sources could not be loaded.'),
          action('Try again',()=>void showSnapshot(message,{citationID}),'rv2-text-action'));
        return;
      }finally{if(sourcesRequest===request)sourcesRequest=null;}
    }
    if(current()&&citationID)revealCitation(message,citationID,attempt);
  }
  async function findPassages(discoveryQuestion,{focus=''}={}){
    if(busy||includeBusy)return;const question=typeof discoveryQuestion==='string'?discoveryQuestion:input.value.trim();
    if(!question&&!focus&&!passageSources.length){notice('Enter a topic to find passages.');return;}
    const attempt=++generation;notice('Finding passages…');
    try{const result=await onFind(question||focus,{focus});if(!valid(attempt))return;notice('');const content=showDetail();content.append(node('h3','','Candidate passages'));
      if(focus)content.append(node('p','rv2-detail-caption',`Source needed: ${focus}`));
      content.append(node('p','rv2-detail-caption','Review the exact text before including it. Relevance does not establish applicability.'));
      const candidates=Array.isArray(result)?result:result.candidates||[];
      const count=node('p','rv2-detail-caption');content.append(count);
      const updateCount=page=>{count.textContent=page.coverage?`Showing ${page.coverage.shownCount} of ${page.coverage.candidateCount} candidates.`:'';count.hidden=!count.textContent;};updateCount(result);
      if(result.searchQuery||result.sourceEditions?.length||result.queryExpansions?.length||result.unresolvedReferences?.length||result.coverageLimitations?.length){
        const notes=node('details','rv2-discovery-notes');notes.append(node('summary','',`Search scope${result.unresolvedReferences?.length?` · ${result.unresolvedReferences.length} unresolved references`:''}`));
        if(result.searchQuery)notes.append(node('p','rv2-detail-caption',`Search terms: ${result.searchQuery}`));
        if(result.queryExpansions?.length)notes.append(node('p','rv2-detail-caption',`Related terms: ${result.queryExpansions.join('; ')}`));
        if(result.sourceEditions?.length)notes.append(node('p','rv2-detail-caption',`Searched: ${[...new Set(result.sourceEditions.map(edition=>edition.codeEdition))].join('; ')}`));
        for(const missing of result.unresolvedReferences||[])notes.append(node('p','rv2-detail-caption',`Unresolved reference: ${missing.title}. ${missing.reason||''}`));
        for(const limitation of result.coverageLimitations||[])notes.append(node('p','rv2-detail-caption',limitation));
        content.append(notes);
      }
      if(!candidates.length)content.append(node('p','','No passages were found. Try another term or browse Reader.'));
      const rows=node('div','rv2-candidates'),seen=new Set();content.append(rows);
      function appendCandidates(items){for(const candidate of items){const identity=candidate.id||`${candidate.codeVersion}:${candidate.sectionID}:${candidate.suggestedText||''}`;if(seen.has(identity))continue;seen.add(identity);
        const row=node('article','rv2-candidate');row.append(node('h4','',passageChipLabel(candidate)),node('p','',candidate.title||''));
        const kind={provision:'Provision',definition:'Definition',table:'Table and notes',scope:'Scope',reference:'Cross-reference'}[candidate.kind];
        if(kind||candidate.reason)row.append(node('p','rv2-detail-caption',[kind,candidate.reason].filter(Boolean).join(' · ')));
        row.append(action('Review in Reader',async()=>{
          if(busy||includeBusy)return;includeBusy=true;update();try{await options.onOpenReader(candidate,{required:true});if(!valid(attempt))return;
            if(candidate.requiresReaderSelection){notice('Select the complete table and its footnotes in Reader before attaching it.');return;}
            const preview=await onReview(candidate);if(!valid(attempt))return;
            if(preview.requiresVisualReview){notice('Select this passage and review its visuals in Reader before attaching it.');return;}
            row.querySelector('.rv2-review')?.remove();const review=node('div','rv2-review');review.append(node('p','rv2-source-text',preview.selection.selectedText));
            const include=action('Include passage',async()=>{if(busy||includeBusy)return;includeBusy=true;update();try{await onInclude(preview.selection);}catch(error){notice(error.message,true);}finally{includeBusy=false;update();}});
            review.append(include);row.append(review);
          }catch(error){if(valid(attempt))notice(error.message,true);}finally{includeBusy=false;update();}
        },'rv2-text-action'));rows.append(row);}}
      appendCandidates(candidates);
      let nextCursor=result.nextCursor,loadingMore=false;
      const more=action('More results',async()=>{
        if(busy||includeBusy||loadingMore||!nextCursor)return;loadingMore=true;more.disabled=true;
        try{const page=await onFind(question||focus,{focus,cursor:nextCursor});if(!valid(attempt))return;
          appendCandidates(page.candidates||[]);updateCount(page);nextCursor=page.nextCursor;more.hidden=!nextCursor;
        }catch(error){if(valid(attempt))notice(error.message,true);}finally{loadingMore=false;more.disabled=false;}
      },'rv2-text-action');more.hidden=!nextCursor;content.append(more);
    }catch(error){if(valid(attempt))notice(error.message,true);}
  }
  function showPendingTurn(question, photos) {
    thread.querySelector('.rv2-welcome')?.setAttribute('hidden','');
    pendingTurn?.remove();
    pendingTurn = node('div','rv2-pending-turn');
    const turnStatus = node('p','rv2-status rv2-turn-status');
    turnStatus.setAttribute('role','status');
    turnStatus.setAttribute('aria-live','polite');
    const bubble=node('div','rv2-user',question);
    if (photos?.length) bubble.append(photoStrip(photos));
    pendingTurn.append(bubble,turnStatus);
    thread.append(pendingTurn);
    return turnStatus;
  }

  if (lastRequest?.stopped && !messages.some(message =>
    (message.requestID || message.researchRequestID) === lastRequest.requestID)) {
    showPendingTurn(lastRequest.question).textContent = 'Stopped.';
  }

  async function sendQuestion({submittedDraft = input.value, editQuestionID, retry, images} = {}) {
    const question = submittedDraft.trim();
    if (attachments?.processing || busy || includeBusy || revealBusy || operationPending() || !question) return false;
    const photos = images ?? (editQuestionID ? lastQuestion?.imageAttachments : attachments?.photos);
    if (photos?.length && question.length < 3) { notice('Enter a question with your images.',true); return false; }
    const photoIDs = photos?.map(photo=>photo.id).join(',') || '';
    if (!lastRequest || (lastRequest.photoIDs || "") !== photoIDs && !images || lastRequest.question !== question || lastRequest.editQuestionID !== editQuestionID || lastRequest.stopped || lastRequest.contextChanged) {
      lastRequest = {question,requestID:crypto.randomUUID(),startedAt:new Date().toISOString(),
        ...(editQuestionID ? {editQuestionID} : {})};
    }
    // Only retain identifiers in session storage. The JPEGs stay in this draft until sent.
    if (photoIDs) lastRequest.photoIDs = photoIDs;
    options.requestStore?.write(lastRequest);
    const attempt = ++generation;
    busy = true;
    detail.hidden = true;
    thread.hidden = false;
    controller = new AbortController();
    const {signal} = controller;
    notice('');
    // Replace the exchange being regenerated, keeping its saved DOM available
    // for a failed edit or retry. Never show two copies of the same question.
    const replaced = exchanges.get(editQuestionID ? lastQuestion : retry)?.filter(element=>!element.hidden) || [];
    for (const element of replaced) element.hidden=true;
    const preserveDraft=Boolean(editQuestionID || lastRequest.preserveDraft);
    const turnStatus = showPendingTurn(question, photos);
    const turnNotice = (text,error=false) => {
      turnStatus.hidden=!text;turnStatus.textContent=text;turnStatus.classList.toggle('is-error',error);onStatus?.(text);
    };
    if (!preserveDraft) input.value = '';
    update();
    turnNotice('Preparing your answer…');
    thread.scrollTop=thread.scrollHeight;
    try {
      await onSend({...lastRequest,...(photos?.length ? {imageAttachments:photos} : {}),signal,onProgress:event=>{
        if(valid(attempt) && !signal.aborted)turnNotice(event.stage==='waiting_for_stop'?'Waiting for the previous request to stop…':event.stage==='checking_citation_support'?'Checking the answer against the sources…':/search|retriev|discover/.test(event.stage)?'Finding relevant code for your question…':'Developing your answer…');
      }});
      if (valid(attempt)) {
        turnNotice(signal.aborted ? 'Stopped.' : '');
        if (!preserveDraft) { onDraft(''); attachments?.clear(); }
        lastRequest = null;
        options.requestStore?.write(null);
      }
      return true;
    } catch(error) {
      if (!valid(attempt)) return false;
      for (const element of replaced) element.hidden=false;
      if (replaced.length) pendingTurn.querySelector('.rv2-user').hidden=true;
      if (signal.aborted) {
        turnNotice('Stopped.');
        return false;
      }
      if (!preserveDraft) input.value = submittedDraft;
      const code = error.payload?.code || error.code;
      if (options.onRefresh && ['RESEARCH_CONTEXT_CHANGED','RESEARCH_CONVERSATION_CHANGED'].includes(code)) {
        turnNotice(error.payload?.passagesChanged
          ? 'The included passages changed. Refresh the conversation before sending again.'
          : 'The conversation changed. Refresh it before sending again.');
        const refresh = action('Refresh conversation', async () => {
          if (busy || includeBusy || !isCurrent()) return;
          refresh.disabled = true;
          if (code === 'RESEARCH_CONTEXT_CHANGED') {
            // The old request belongs to the prior context. Keep the text
            // available for review and assign a new ID on the next send.
            lastRequest = {...lastRequest, contextChanged:true};
            options.requestStore?.write(lastRequest);
          }
          includeBusy = true;
          update();
          try { await options.onRefresh(); }
          catch (refreshError) { if (isCurrent()) { notice(refreshError.message,true); refresh.disabled=false; } }
          finally { includeBusy=false; update(); }
        }, 'rv2-text-action');
        turnStatus.append(refresh);
      } else {
        turnNotice(error.message,true);
      }
      if (code === 'V2_REVIEW_FAILED') {
        lastRequest = null;
        options.requestStore?.write(null);
        if (!preserveDraft) {
          const retry=action('Retry answer',()=>{retry.remove();void sendQuestion();},'rv2-text-action');
          turnStatus.append(retry);
        }
      }
      return false;
    } finally {
      busy=false;
      controller=null;
      update();
      options.onSendSettled?.();
    }
  }
  composer.addEventListener('submit',event=>{event.preventDefault();void sendQuestion();});
  input.addEventListener('keydown',event=>{if(event.key==='Enter'&&!event.shiftKey&&!event.isComposing){event.preventDefault();void sendQuestion();}});
  update();
  let initialScroll=null,committed=false;
  const positionThread=()=>{
    if(disposed||!root.isConnected||!(thread.clientHeight>0))return false;
    // Saved conversations appear at their final position before paint. The
    // thread's normal smooth scrolling is reserved for later user navigation.
    const behavior=thread.style.scrollBehavior;
    thread.style.scrollBehavior='auto';
    if(revealEntry)thread.scrollTop+=revealEntry.getBoundingClientRect().top-thread.getBoundingClientRect().top-70;
    else thread.scrollTop=messages.length||pendingTurn?thread.scrollHeight:0;
    thread.style.scrollBehavior=behavior || '';
    initialScroll?.disconnect();
    return true;
  };
  const commit=()=>{
    if(committed||disposed)return;
    committed=true;
    if(presentation?.thread){
      presentation.thread.replaceChildren(...thread.childNodes);
      thread=presentation.thread;
    }
    thread.hidden=false;
    chat.replaceChildren(mobileHistory,thread,detail,status,operationStatus,composer);
    root.replaceChildren(rail,divider,chat,sourcesRail);
    syncSourcesRail();
    if(sourcesSnapshot&&sourcesMessage)renderSnapshot(sourcesSnapshot,sourcesMessage);
    else sourcesBody.append(node('p','rv2-detail-caption','Choose Sources used below an answer.'));
    sourcesBody.scrollTop=retainedSources?.scrollTop||0;
    options.onHistoryRailChange?.(!historyCollapsed,{initial:true});
    options.onSourcesRailChange?.(sourcesExpanded,sourcesRail,{reveal:false});
    if(sourcesExpanded&&sourcesMessage&&!sourcesSnapshot)void showSnapshot(sourcesMessage);
    historyTitles.refresh();
    resizeInput();
    if(typeof ResizeObserver==='function'){composerResize=new ResizeObserver(resizeInput);composerResize.observe(input);}
    // First mounts can be detached; retained threads can be positioned now.
    if(messages.length||pendingTurn){initialScroll=new ResizeObserver(positionThread);initialScroll.observe(thread);}
    positionThread();
    if(revealEntry)revealController=revealResearchAnswer({entry:revealEntry,tokens:revealTokens,isCurrent,
      onDone:()=>{revealBusy=false;update();}});
  };
  if(!presentation)commit();
  return {element:root,commit,capturePresentation:()=>({root,chat,thread,sources:{conversationID:conversation?.id,messageID:sourcesMessage?.id,snapshot:sourcesSnapshot,expanded:sourcesExpanded,selectedCitationID,scrollTop:sourcesBody.scrollTop}}),dispose(){if(disposed)return;disposed=true;attachments?.dispose();sourcesGeneration++;sourceFocusAnimation?.cancel();stopObservingOperations?.();options.historyManagement?.dispose();generation++;controller?.abort();initialScroll?.disconnect();composerResize?.disconnect();revealController?.dispose();questionRail.dispose();historyTitles.dispose();},focus(){input.focus({preventScroll:true});},
    canRefreshConversation:()=>!disposed&&!attachments?.processing&&!busy&&!includeBusy&&!operationPending()&&!historyLocked()&&!thread.querySelector('.rv2-edit-question'),
    replaceHistory(items,hasMore){
      if(!isCurrent()||!root.isConnected||historyLocked())return false;
      const focusedID=list.contains?.(document.activeElement) && document.activeElement?.dataset.conversationId;
      knownQuestions.clear();
      historyRecords.length=0;
      appendQuestions(items);
      if(more)more.hidden=!hasMore;
      if(focusedID)Array.from(list.querySelectorAll('.rv2-question-link')).find(button=>button.dataset.conversationId===focusedID)?.focus({preventScroll:true});
      return true;
    },
    focusAnswer(answerID){
      const answer=Array.from(thread.querySelectorAll('.rv2-answer')).find(entry=>entry.dataset.messageId===answerID);
      if(disposed || !answer || !root.isConnected)return false;
      // A saved-answer link takes precedence over the initial latest-message scroll.
      initialScroll?.disconnect();answer.tabIndex=-1;answer.focus({preventScroll:true});answer.scrollIntoView({block:'center'});return true;
    }};
}
