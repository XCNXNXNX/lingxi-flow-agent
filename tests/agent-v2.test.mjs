// Runs the real .ets agent, gate, registry, endpoint policy and network transport with
// deterministic HarmonyOS adapters. This is NOT a DevEco/ArkUI build or a device test.
import { test, beforeEach, after } from 'node:test';
import assert from 'node:assert/strict';
import { stripTypeScriptTypes } from 'node:module';
import { readFileSync, writeFileSync, mkdtempSync, mkdirSync, rmSync } from 'node:fs';
import { resolve, dirname, join, relative } from 'node:path';
import { tmpdir } from 'node:os';
import { pathToFileURL } from 'node:url';

const source = resolve('entry/src/main/ets');
const temp = mkdtempSync(join(tmpdir(), 'lingxi-v2-test-'));
const written = new Set();
const actual = new Set(['engine/AgentCore', 'engine/RunControl', 'engine/ToolRegistry',
  'services/ApiClient', 'services/EndpointPolicy', 'model/Types', 'utils/TextFormatter']);
const state = {
  calls: [], requests: [], queue: [], messages: [], checkpoints: [], knowledge: 0,
  config: {apiKey:'mock-key', baseUrl:'https://api.example.test/v1',model:'mock-model',maxTokens:128,temperature:0},
  failCheckpoint: false, nonStream:true,
};
globalThis.__lingxiTest = state;
const stubCode = {
  '@kit.AbilityKit': 'export const common = {};',
  '@kit.ArkTS': `export const util = {TextDecoder: class { constructor(){ this.decoder=new TextDecoder() } decodeWithStream(data){return this.decoder.decode(data,{stream:true})} }};`,
  '@kit.NetworkKit': `
    const s=globalThis.__lingxiTest;
    class Request {
      handlers={}; destroyed=false;
      on(name, handler){this.handlers[name]=handler}
      off(name){delete this.handlers[name]}
      destroy(){this.destroyed=true; s.destroyed=(s.destroyed||0)+1}
      next(url, options){s.requests.push({url,options,request:this});const item=s.queue.shift();if(!item)throw Error('unexpected request');return item}
      async request(url, options){const item=this.next(url,options);if(item.hold)return new Promise(()=>{});if(item.error)throw Error(item.error);return {responseCode:item.code||200,result:JSON.stringify(item.body)}}
      async requestInStream(url,options){const item=this.next(url,options);if(item.hold)return new Promise(()=>{});if(item.error)throw Error(item.error);for(const fragment of item.frames||[]){if(this.destroyed)break;this.handlers.dataReceive?.(new TextEncoder().encode(fragment).buffer)}this.handlers.dataEnd?.();return item.code||200}
    }
    export const http={createHttp:()=>new Request(),RequestMethod:{POST:'POST',GET:'GET'}};
  `,
  'utils/Logger': 'export const Logger={info(){},warn(){},error(){},debug(){}};',
  'engine/DatabaseService': `
    const s=globalThis.__lingxiTest;
    export const dbService={
      async ensureChat(){}, async getKV(){return null}, async setKV(){},
      async storeMessage(msg){if (s.failCheckpoint && msg.content.includes('意图已记录'))throw Error('disk unavailable');
        const i=s.messages.findIndex(m=>m.id===msg.id);const snapshot=JSON.parse(JSON.stringify(msg));
        if(i>=0)s.messages[i]=snapshot;else s.messages.push(snapshot);s.checkpoints.push(snapshot);},
      async getMessages(id){return s.messages.filter(m=>m.chatId===id)}
    };
  `,
  'services/ConfigService': `const s=globalThis.__lingxiTest;export const configService={
    async getApiConfig(){return {...s.config}},async hasApiKey(){return !!s.config.apiKey},
    async getFastMode(){return false},async getNonStreamMode(){return s.nonStream},async getSystemPrompt(){return ''}};`,
  'engine/RagService': 'export const ragService={async retrieve(){globalThis.__lingxiTest.knowledge++;return ["资料"]},async retrieveLocal(){globalThis.__lingxiTest.knowledge++;return ["本地资料"]}};',
  'services/SkillPackService': 'export const skillPackService={async init(){},getEnabledPacksPrompt(){return ""}};',
  'services/McpClient': 'export const mcpClient={async initAndRegister(){}};',
};
for(const [module, methods] of Object.entries({
  FileTools:['initFileTools','registerFileTools'],ReminderTools:['initReminderTools','registerReminderTools'],
  CalendarTools:['initCalendarTools','registerCalendarTools'],WeatherTools:['registerWeatherTools'],
  WebTools:['registerWebTools'],MemoryTools:['initMemoryTools','registerMemoryTools'],TaskTools:['registerTaskTools']
})) stubCode['tools/'+module]=methods.map(name=>'export function '+name+'(){}').join('\n');

function compile(key) {
  const file = join(temp,key.replace('@','platform/')+'.mjs');
  if (written.has(key)) return file;
  written.add(key); mkdirSync(dirname(file),{recursive:true});
  if (!actual.has(key)) {
    assert.ok(key in stubCode,'Unexpected adapter '+key); writeFileSync(file,stubCode[key]);return file;
  }
  let content = readFileSync(join(source,key+'.ets'),'utf8');
  let count=0;
  content=content.replace(/import\s*\{([^}]+)\}\s*from\s*['"]([^'"]+)['"]/g, (_, names, spec) => {
    const dep=spec.startsWith('.')?relative(source,resolve(source,dirname(key),spec)):spec;
    const path=pathToFileURL(compile(dep)).href; const alias='__i'+count++;
    return `import * as ${alias} from '${path}'; const {${names}}=${alias};`;
  });
  const js=stripTypeScriptTypes(content,{mode:'transform'});
  writeFileSync(file,js);return file;
}
const { AgentCore }=await import(pathToFileURL(compile('engine/AgentCore')).href);
const { RunControl, toolRisk }=await import(pathToFileURL(compile('engine/RunControl')).href);
const { ApiClient }=await import(pathToFileURL(compile('services/ApiClient')).href);
const { normalizeModelEndpoint }=await import(pathToFileURL(compile('services/EndpointPolicy')).href);
const { ToolRegistry }=await import(pathToFileURL(compile('engine/ToolRegistry')).href);
const schema={type:'object',properties:{path:{type:'string'},content:{type:'string'}},required:['path','content']};
const msg=(text='完成')=>({body:{id:'response',choices:[{index:0,finish_reason:'stop',message:{role:'assistant',content:text}}],usage:{prompt_tokens:1,completion_tokens:1,total_tokens:2}}});
const call=(id='call_1',name='write_file',args='{"path":"a","content":"hi"}')=>({id,type:'function',function:{name,arguments:args}});
const tools=(list, finish='tool_calls')=>({body:{id:'response',choices:[{index:0,finish_reason:finish,message:{role:'assistant',content:null,tool_calls:list}}],usage:{prompt_tokens:1,completion_tokens:1,total_tokens:2}}});
function core(){
  const c=new AgentCore();
  c.getToolRegistry().registerTool('write_file','write sandbox file',schema,async input=>{state.calls.push(['write',input.path]);return '已写入';});
  c.getToolRegistry().registerTool('get_current_time','local time',{type:'object',properties:{}},async()=>{state.calls.push(['clock']);return '10:00';});
  c.getToolRegistry().registerTool('remote_test','remote',{type:'object',properties:{}},async()=>{state.calls.push(['remote']);return 'ok';});
  c.getToolRegistry().registerTool('read_file','read',{type:'object',properties:{}},async()=>{throw Error('not found');});
  return c;
}
const run=async(c, options, id='chat', stream=false)=>{const events=[];await c[stream?'runAgentStream':'runAgent']('task',id,e=>events.push(e),options);return events;};
const done=events=>events.find(e=>e.type==='done')?.outcome;
beforeEach(()=>{state.calls=[];state.requests=[];state.queue=[];state.messages=[];state.checkpoints=[];state.knowledge=0;state.failCheckpoint=false;state.nonStream=true;state.destroyed=0});
after(()=>rmSync(temp,{recursive:true,force:true}));

test('endpoint policy accepts TLS and loopback only; normalizes copied completion URL',()=>{
  assert.equal(normalizeModelEndpoint('https://api.example.test/v1/chat/completions/'),'https://api.example.test/v1');
  assert.equal(normalizeModelEndpoint('http://127.0.0.1:11434/v1'),'http://127.0.0.1:11434/v1');
  for(const u of ['http://remote.test/v1','https://u@remote.test/v1','https://remote.test/v1?key=x','file:///tmp/a','http://localhost.evil.test'])assert.throws(()=>normalizeModelEndpoint(u));
});

test('ordinary pure chat does not send tools or knowledge',async()=>{
  state.queue.push(msg('hello'));const ev=await run(core(),{allowTools:false});
  assert.equal(done(ev),'complete');assert.equal(state.knowledge,0);
  const payload=JSON.parse(state.requests[0].options.extraData);assert.ok(!payload.tools?.length);
  assert.equal(state.messages.at(-1).content,'hello');
});

test('approved tools execute serially, checkpoint before side effect, and persist exact results',async()=>{
  state.queue.push(tools([call(),call('call_2','get_current_time','{}')]),msg());
  const approvals=[];const ev=await run(core(),{allowTools:true,approve:async req=>{approvals.push(req);assert.equal(state.calls.length,0);return true;}});
  assert.equal(done(ev),'complete');assert.equal(approvals.length,1);
  assert.deepEqual(state.calls,[['write','a'],['clock']]);
  assert.ok(state.checkpoints.some(m=>m.content.includes('意图已记录')&&m.toolCalls[0].isError));
  assert.equal(state.messages.at(-1).toolCalls.length,2);
  const second=JSON.parse(state.requests[1].options.extraData);
  assert.equal(second.messages.filter(m=>m.role==='tool').length,2);
});
test('deny tool or background no UI: no mutation and no success outcome',async()=>{
  for(const options of [{allowTools:true,approve:async()=>false},undefined]){
    state.queue.push(tools([call()]),msg('done'));const ev=await run(core(),options,'c'+String(!!options));
    assert.equal(done(ev),'partial');
  }
  assert.equal(state.calls.length,0);
});
test('pure chat rejects even hallucinated tool calls',async()=>{
  state.queue.push(tools([call()]),msg());assert.equal(done(await run(core(),{allowTools:false,approve:async()=>true})),'partial');
  assert.equal(state.calls.length,0);
});
test('duplicate remote or write call IDs and repeated write args are not replayed',async()=>{
  state.queue.push(tools([call(),call('call_2'),call('call_2')]),msg());
  const ev=await run(core(),{allowTools:true,approve:async()=>true});
  assert.equal(done(ev),'partial');assert.equal(state.calls.length,1);
});
test('invalid JSON, unknown tools and schema violations do not execute',async()=>{
  state.queue.push(tools([call('i','write_file','{'),call('j','remote_missing','{}'),call('k','write_file','{"path":4}')]));
  const ev=await run(core(),{allowTools:true,approve:async()=>true});
  assert.equal(done(ev),'partial');assert.equal(state.calls.length,0);
});
test('malformed stream finish or clipped tool_calls do not execute',async()=>{
  state.queue.push(tools([call()],'length')); const ev=await run(core(),{allowTools:true,approve:async()=>true});
  assert.equal(done(ev),'partial');assert.equal(state.calls.length,0);
});
test('failed intent checkpoint prevents tool execution',async()=>{
  state.failCheckpoint=true;state.queue.push(tools([call()]));
  const ev=await run(core(),{allowTools:true,approve:async()=>true});
  assert.ok(ev.some(e=>e.type==='error'));assert.equal(state.calls.length,0);
});
test('stop while approval is pending prevents side effect and returns stopped',async()=>{
  const c=core();state.queue.push(tools([call()]));
  const ev=await run(c,{allowTools:true,approve:async()=>{c.stop('chat');return true;}});
  assert.equal(done(ev),'stopped');assert.equal(state.calls.length,0);
});
test('stop cancels an outstanding model request, releases the session lock',async()=>{
  const c=core();state.queue.push({hold:true});
  const promise=run(c,{allowTools:true});
  while(!state.requests.length)await new Promise(r=>setTimeout(r,1));
  assert.equal(c.isRunning('chat'),true);c.stop('chat');
  const ev=await promise;assert.equal(done(ev),'stopped');
  assert.equal(c.isRunning('chat'),false);assert.equal(state.requests[0].request.destroyed,true);
});
test('same chat cannot launch a second simultaneous agent run',async()=>{
  const c=core();state.queue.push({hold:true});const first=run(c,{allowTools:false});
  while(!state.requests.length)await new Promise(r=>setTimeout(r,1));
  const second=await run(c,{allowTools:false});assert.ok(second.some(e=>e.type==='error'));c.stop('chat');await first;
});
test('knowledge only when explicitly enabled',async()=>{
  state.queue.push(msg());await run(core(),{allowTools:false,useKnowledge:true});assert.equal(state.knowledge,1);
});
test('tool failures preserve truth and trigger bounded failure breaker',async()=>{
  state.queue.push(tools([call('a','read_file','{}'),call('b','read_file','{}'),call('c','read_file','{}'),call('d','write_file')]));
  const ev=await run(core(),{allowTools:true,approve:async()=>true});
  assert.equal(done(ev),'partial');assert.equal(state.calls.length,0);
});
test('registry prevents duplicate registration and rejects malformed/required/wrong types',async()=>{
  const r=new ToolRegistry();r.registerTool('x','x',schema,async()=>{state.calls.push(1);return'ok'});
  assert.throws(()=>r.registerTool('x','x',schema,async()=>''));
  for(const raw of ['null','[]','{}','{"path":4,"content":"x"}'])assert.equal((await r.executeTool('x',raw,'id')).isError,true);
  assert.equal(state.calls.length,0);
});
test('HTTP non-200 and missing choices error without retry; no raw response secrets',async()=>{
  state.queue.push({code:401,body:{error:'secret'}});const ev=await run(core(),{allowTools:false});
  assert.match(ev.find(e=>e.type==='error').error,/401/);assert.equal(state.requests.length,1);
  assert.ok(!JSON.stringify(ev).includes('secret'));
});
test('real SSE parser accumulates split tool arguments then gates only after complete response',async()=>{
  const frame=o=>'data: '+JSON.stringify(o)+'\n\n';
  const delta=(d,finish_reason=null)=>frame({choices:[{index:0,delta:d,finish_reason}]});
  state.nonStream=false;
  state.queue.push({frames:[delta({tool_calls:[{index:0,id:'ss',function:{name:'write_file',arguments:'{"path":"a",'}}]}),
    delta({tool_calls:[{index:0,function:{arguments:'"content":"hello"}'}}]}),delta({},'tool_calls'),'data: [DONE]\n\n']},
    {frames:[delta({content:'OK'}),delta({},'stop'),'data: [DONE]\n\n']});
  const ev=await run(core(),{allowTools:true,approve:async()=>{assert.equal(state.requests[0].request.destroyed,true);return true;}},'chat',true);
  assert.equal(done(ev),'complete');assert.equal(state.calls.length,1);
});
test('SSE incomplete or HTTP error cannot dispatch even if tool arguments already parse',async()=>{
  state.nonStream=false;
  const frame='data: '+JSON.stringify({choices:[{delta:{tool_calls:[{index:0,id:'ss',function:call().function}]}}]})+'\n\n';
  state.queue.push({frames:[frame]});
  const ev=await run(core(),{allowTools:true,approve:async()=>true},'chat',true);
  assert.ok(ev.some(e=>e.type==='error'));assert.equal(state.calls.length,0);
});
test('stop aborts blocked SSE and no model fallback runs',async()=>{
  state.nonStream=false;state.queue.push({hold:true});const c=core();const first=run(c,{allowTools:true},'chat',true);
  while(!state.requests.length)await new Promise(r=>setTimeout(r,1));c.stop('chat');
  assert.equal(done(await first),'stopped');assert.equal(state.requests.length,1);
});
test('model discovery only sends key to exact configured provider path',async()=>{
  const c=new ApiClient(state.config);
  await assert.rejects(c.fetchModels('https://evil.test/models'));assert.equal(state.requests.length,0);
  state.queue.push({body:{data:[{id:'a'},{id:'b'}]}});assert.deepEqual(await c.fetchModels('https://api.example.test/v1/models'),['a','b']);
});
test('risk classifications are fail-closed for unknown remote names',()=>{assert.equal(toolRisk('get_current_time'),'local');assert.equal(toolRisk('read_file'),'private');assert.equal(toolRisk('write_file'),'write');assert.equal(toolRisk('mcp_new'),'external');});
test('stop releases an approval promise that never resolves',async()=>{
  const c=core();state.queue.push(tools([call()]));
  let waiting=false;
  const p=run(c,{allowTools:true,approve:()=>{waiting=true;return new Promise(()=>{})}});
  while(!waiting)await new Promise(r=>setTimeout(r,1));
  c.stop('chat');assert.equal(done(await p),'stopped');assert.equal(state.calls.length,0);
});
test('stop while a tool is executing preserves its result and skips later tools',async()=>{
  const c=core();let toolStarted=false;let release;
  c.getToolRegistry().registerTool('slow','slow',{type:'object',properties:{}},async()=>{
    toolStarted=true;await new Promise(resolve=>{release=resolve});state.calls.push(['slow']);return 'ok';
  });
  state.queue.push(tools([call('slow1','slow','{}'),call('later')]));
  const p=run(c,{allowTools:true,approve:async()=>true});
  while(!toolStarted)await new Promise(r=>setTimeout(r,1));
  c.stop('chat');release();
  const events=await p;assert.equal(done(events),'stopped');assert.deepEqual(state.calls,[['slow']]);
  assert.equal(state.messages.at(-1).toolCalls[0].result,'ok');
});
test('model channel is snapshotted for a turn, even if active config changes during approval',async()=>{
  const initial=state.config;state.queue.push(tools([call()]),msg());
  try {
    await run(core(),{allowTools:true,approve:async()=>{state.config={...initial,model:'other',apiKey:'other-key'};return true}});
    for(const req of state.requests){assert.equal(JSON.parse(req.options.extraData).model,'mock-model');assert.equal(req.options.header.Authorization,'Bearer mock-key')}
  } finally {state.config=initial}
});
test('SSE with complete tool arguments but non-200 status never executes',async()=>{
  state.nonStream=false;const frame='data: '+JSON.stringify({choices:[{finish_reason:'tool_calls',delta:{tool_calls:[{index:0,id:'ss',function:call().function}]}}]})+'\n\n';
  state.queue.push({code:403,frames:[frame,'data: [DONE]\n\n']});
  assert.ok((await run(core(),{allowTools:true,approve:async()=>true},'chat',true)).some(e=>e.type==='error'));assert.equal(state.calls.length,0);
});
