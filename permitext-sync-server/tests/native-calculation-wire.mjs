import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {normalizeProjectCalculation} from '../calculation-contract.mjs';
const [models,notebook]=await Promise.all(['CodeModels','ResearchNotebookModels'].map(name=>
  readFile(new URL('../../NYC CC APP/permitext/Models/'+name+'.swift',import.meta.url),'utf8')));
function type(source,marker){
  const start=source.indexOf(marker);
  assert(start>=0);
  return source.slice(start,source.indexOf('\n}',start)+2);
}
const swift = [
  'import Foundation',type(notebook,'indirect enum NotebookJSONValue'),
  ...['BackendAuthContext','CalculationWrite','CalculationRequest','CalculationResponse'].map(name=>type(models,'struct '+name+':')),
  `let auth = BackendAuthContext(accountUserID:"a", bearerToken:nil)
let input = ["area":NotebookJSONValue.string("2400")]
let item = CalculationWrite(calculationID:"calc", expectedVersion:7,
    context:#"["project","2152","edition","manual"]"#, input:input, savedNote:nil,savedFingerprint:nil)
for write in [item,nil] {
    let request = CalculationRequest(auth:auth,projectID:"project",knownRevision:write == nil ? "revision" : nil,write:write)
    print(String(decoding:try JSONEncoder().encode(request),as:UTF8.self))
}
let response = try JSONDecoder().decode(CalculationResponse.self,from:Data(#"{"calculation":{"version":8,"input":{"area":"2400"}}}"#.utf8))
print(String(decoding:try JSONEncoder().encode(response),as:UTF8.self))`
].join('\n');
const [write,list,receipt]=execFileSync('xcrun',['swift','-'],{input:swift,encoding:'utf8'}).trim().split('\n').map(line=>JSON.parse(line));
assert.equal(normalizeProjectCalculation(write,'project').input.area,'2400');
assert.equal(write.calculationID,'calc');
assert.equal(write.expectedVersion,7);
assert.deepEqual(list,{auth:{accountUserID:'a'},projectID:'project',knownRevision:'revision'});
assert.equal(receipt.calculation.version,8);
assert.equal(receipt.calculation.input.area,'2400');
