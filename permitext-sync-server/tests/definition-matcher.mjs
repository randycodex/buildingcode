import test from 'node:test';
import assert from 'node:assert/strict';
import {createDefinitionMatcher} from '../public/definition-matcher.js';
import {createChapterDefinitionLookup} from '../public/reader-definitions.js';

test('chapter sections reuse identical vocabularies and retain scoped definitions and occurrence exceptions', () => {
  const general = {term:'building'};
  const limited = {term:'hall', applicableSections:['104'], excludedExactSections:['104.2']};
  const constrained = {term:'road', applicableExactSections:['110']};
  const lookup = createChapterDefinitionLookup([general, limited, constrained]);
  assert.equal(lookup('101').entries, lookup('103').entries);
  assert.equal(lookup('104').entries, lookup('104.1').entries);
  assert.deepEqual(lookup('104.2').entries, [general]);
  assert.deepEqual(lookup('110').entries, [general, constrained]);
  assert.deepEqual(lookup(undefined).entries, [general]);
  assert.equal(lookup('104').sectionNumber, '');

  const entry = {id:'a', term:'unit', excludedOccurrences:[
    {section:'203', phrases:[{text:'unit price', occurrence:0}]}
  ]};
  const withRules = createChapterDefinitionLookup([entry]);
  for (const [section, count] of [['202', 2], ['203.1', 1]]) {
    const selection = withRules(section);
    assert.equal(createDefinitionMatcher(selection.entries, selection)('Unit price per unit').length, count);
  }
});

test('inline definition headings stop links without suppressing preceding application prose',()=>{
 const match=createDefinitionMatcher([{id:'a',term:'LICENSE'}]);
 const text='A license is required. **§28-401.3 Definitions. LICENSE. A license meaning.';
 assert.deepEqual(match(text).map(m=>m.text),['license']);
 assert.equal(match('A license is required in the next passage.').length,1);
});

test('matches whole terms and longest phrases without changing source text',()=>{
 const match=createDefinitionMatcher([{id:'a',term:'FIRE'},{id:'b',term:'FIRE WALL'}]);
 assert.deepEqual(match('Fire wall; fire. Fireworks.').map(m=>[m.text,m.entries[0].id]),[['Fire wall','b'],['fire','a']]);
});
test('matches wrapped phrases and retains original offsets',()=>{
 const source='A fire\n  wall is here.';
 const [m]=createDefinitionMatcher([{id:'a',term:'FIRE WALL'}])(source);
 assert.equal(source.slice(m.start,m.end),'fire\n  wall');
 assert.equal(m.entries[0].id,'a');
});
test('does not guess plurals and keeps multiple applicable sources explicit',()=>{
 const match=createDefinitionMatcher([{id:'a',term:'EXIT'},{id:'b',term:'EXIT'}]);
 assert.equal(match('exits').length,0);
 assert.equal(match('exit')[0].entries.length,2);
});
test('recognizes only explicit aliases and respects Unicode word boundaries',()=>{
 const match=createDefinitionMatcher([{id:'a',term:'EXIT',aliases:['EXITS']}]);
 assert.equal(match('éexit exité').length,0);
 assert.equal(match('exits')[0].entries[0].id,'a');
});
test('a partial longer phrase does not suppress a valid shorter whole term',()=>{
 const match=createDefinitionMatcher([{id:'a',term:'FIRE'},{id:'b',term:'FIRE WALL'}]);
 assert.deepEqual(match('fire wallboard').map(m=>m.text),['fire']);
});
test('large chapters preserve Unicode boundaries and match offsets',()=>{
 const match=createDefinitionMatcher([{id:'exit',term:'EXIT'}]);
 const text=('𝒜exit exit𝒜 exit. ').repeat(10000);
 const matches=match(text);
 assert.equal(matches.length,10000);
 for(const item of matches)assert.equal(text.slice(item.start,item.end),'exit');
});

test('explicit plural aliases respect word boundaries and longer defined phrases',()=>{
 const match=createDefinitionMatcher([{id:'story',term:'STORY',aliases:['STORIES']},{id:'unit',term:'DWELLING UNIT',aliases:['DWELLING UNITS']},{id:'dwelling',term:'DWELLING',aliases:['DWELLINGS']}]);
 assert.deepEqual(match('Stories contain dwelling units; dwellings. Storytelling histories.').map(m=>[m.text,m.entries[0].id]),[['Stories','story'],['dwelling units','unit'],['dwellings','dwelling']]);
});

test('inline legal declaration does not define its own label',()=>{
 const match=createDefinitionMatcher([{id:'private',term:'PRIVATE DWELLING'}]);
 assert.deepEqual(match('Private dwelling. The term "private dwelling" means a rented unit.'),[]);
 assert.equal(match('The owner of a private dwelling shall install a device.').length,1);
});
