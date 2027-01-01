// Source/package checks; no claim of native compilation.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { stripTypeScriptTypes } from 'node:module';

const root='entry/src/main/ets';
const routes=JSON.parse(readFileSync('entry/src/main/resources/base/profile/main_pages.json','utf8')).src;
test('all registered pages exist, task history is routed, bundle identity preserved',()=>{
  for(const route of routes)assert.ok(existsSync(join(root,route+'.ets')),route);
  assert.ok(routes.includes('pages/TaskHistoryPage'));
  const app=JSON.parse(readFileSync('AppScope/app.json5','utf8')).app;
  assert.equal(app.bundleName,'com.lingxiflow.app');assert.equal(app.versionName,'2.0.0');
});
test('literal ArkUI router destinations are registered',()=>{
  for(const folder of ['pages','entryability']){
    for(const file of readdirSync(join(root,folder)).filter(f=>f.endsWith('.ets'))){
      const text=readFileSync(join(root,folder,file),'utf8');
      for(const match of text.matchAll(/(?:url:\s*|loadContent\()'((?:pages\/)\w+)'/g))
        assert.ok(routes.includes(match[1]),file+': '+match[1]);
    }
  }
});
test('all non-ArkUI production modules parse as TypeScript (not ArkTS typechecking)',()=>{
  let count=0;
  for(const folder of ['engine','model','services','tools','utils','entryability','entrybackupability']){
    for(const file of readdirSync(join(root,folder)).filter(f=>f.endsWith('.ets'))){
      const text=readFileSync(join(root,folder,file),'utf8');
      assert.doesNotThrow(()=>stripTypeScriptTypes(text,{mode:'transform'}),file);count++;
    }
  }
  assert.ok(count>20);
});
test('tool dispatch is centralized, there is no eager callback in transport',()=>{
  const api=readFileSync(join(root,'services/ApiClient.ets'),'utf8');
  const agent=readFileSync(join(root,'engine/AgentCore.ets'),'utf8');
  assert.ok(!api.includes('onEagerToolCall'));
  assert.equal((agent.match(/toolRegistry\.executeTool\(/g)||[]).length,1);
  assert.match(agent,/control\.dispatch\(/);
});
