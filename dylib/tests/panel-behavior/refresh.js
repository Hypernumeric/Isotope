"use strict";
const assert = require("node:assert/strict");
const {execFileSync} = require("node:child_process");
const src = execFileSync(process.argv[2], ["refresh"], {encoding:"utf8"});
const app = (appid, installed=true) => ({appid, local_per_client_data:{installed, is_invalid_os_type:true}});
const apps = [app(11),app(12),app(13),app(14,false),app(15),app(16),app(17),app(0),app(0x80000001)];
apps[5].local_per_client_data = {installed:true,is_available_on_current_platform:true};
const calls = [];
const host = {appStore:{m_mapApps:new Map(apps.map(a=>[a.appid,a]))},
  __NOTPROTON_NATIVE_PLATFORM__:{windows:new Set([11,12,13,14,16,17,0,0x80000001]),mac:new Set([13])},
  MSCXRoute:async (route,id)=>{assert.equal(route,"NotProton.RefreshIsotope#1");calls.push(id);
    if(id===12) throw new Error("unavailable");}};
(async()=>{
  const start = new Function("window","return "+src);
  await start(host);
  assert.deepEqual(calls,[11,12,17]);
  host.MSCXRefreshApp(apps[0]);
  apps[3].local_per_client_data.installed=true;
  host.MSCXRefreshApp(apps[3]); host.MSCXRefreshApp(apps[3]);
  await new Promise(r=>setImmediate(r));
  assert.deepEqual(calls,[11,12,17,14]);
  await start(host);
  assert.deepEqual(calls,[11,12,17,14]);
  const late = {appStore:host.appStore};
  await start(late);
  late.MSCXRoute=host.MSCXRoute;
  await late.MSCXRefreshApp({appid:18,local_per_client_data:{installed:true,is_available_on_current_platform:false}});
  assert.deepEqual(calls,[11,12,17,14,18]);
  // Steam can initialize the library before the first request has a transport.
  // Only a known pre-send failure may be retried. A service refusal is final.
  const starting = app(19), rejected = app(20), unavailable = app(21);
  const tries = [];
  const pending = [];
  const startupHost = {
    appStore:{m_mapApps:new Map([starting,rejected,unavailable].map(a=>[a.appid,a]))},
    MSCXRoute:async (route,id)=>{
      assert.equal(route,"NotProton.RefreshIsotope#1");
      tries.push(id);
      if (id === 20) throw "result 2";
      if (id === 21 || tries.length === 1) throw "no transport";
    },
    setTimeout:f=>pending.push(f),
  };
  await start(startupHost);
  assert.deepEqual(tries,[19,20,21]);
  assert.ok(pending.length,"retry when Steam's transport was not ready");
  for (const f of pending.splice(0)) await f();
  await new Promise(r=>setImmediate(r));
  for (const a of startupHost.appStore.m_mapApps.values()) await startupHost.MSCXRefreshApp(a);
  assert.deepEqual(tries,[19,20,21,19,21]);
  assert.equal(pending.length,0,"no loop when the transport never appears");

  const state = app(22);
  const observed = startupHost.appStore.m_mapApps;
  observed.set(22,state);
  const queued = startupHost.MSCXRefreshApp(state);
  state.local_per_client_data = {installed:false,is_invalid_os_type:true};
  await queued;
  assert.equal(tries.includes(22),false,"no refresh after uninstall");
  state.local_per_client_data.installed=true;
  const replaced = startupHost.MSCXRefreshApp(state);
  observed.set(22,app(22,false));
  await replaced;
  assert.equal(tries.includes(22),false,"no refresh of a replaced app");
  observed.set(22,state);
  const nowHealthy = startupHost.MSCXRefreshApp(state);
  state.local_per_client_data = {installed:true,is_available_on_current_platform:true};
  await nowHealthy;
  assert.equal(tries.includes(22),false,"no refresh after Steam fixed its own state");
  state.local_per_client_data.is_invalid_os_type=true;
  await startupHost.MSCXRefreshApp(state);
  assert.deepEqual(tries,[19,20,21,19,21,22],"skipped app is still eligible later");
  console.log("PASS automatic library refresh, exclusions, late install and bounded startup recovery");
})().catch(e=>{console.error(e);process.exitCode=1});
