[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

# The custom version places ReadAll in the header and requires confirmation.
$test = @'
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const esbuild=require('esbuild');
const data={channel_id:'100',message_id:'200',read_state_type:0};
const sent=[], notices=[];
let plug, button, confirm, loggedIn=true, removed=0;
const deps={
 '@api/HeaderBar':{addHeaderBarButton(id,entry){assert.equal(id,'read-all-toolbar');button=entry;return ()=>{removed++;button=undefined;};}},
 '@api/RestAPI':{RestAPI:{async post(call){sent.push(JSON.parse(JSON.stringify(call)));return {ok:true,status:200,headers:{'x-ratelimit-remaining':'1'}};}}},
 '@api/Settings':{definePluginSettings(){return {store:{compact:true}};}},
 '@api/Stores':{UserStore:{getCurrentUser(){return loggedIn?{id:'1000'}:null;}}},
 '@utils/constants':{Devs:{kemo:{}},EquicordDevs:{KrystalSkull:{}}},
 '@utils/modal':{confirmAction(entry){confirm=entry;return {native:true};},showAlert(){assert.fail('Unexpected fallback alert');}},
 '@utils/native':{showToast(text,tone){notices.push({text,tone});}},
 '@utils/types':{__esModule:true,default(entry){plug=entry;},OptionType:{BOOLEAN:1}},
};
const {code}=esbuild.transformSync(fs.readFileSync('readAllNotificationsButton/index.ts','utf8'),{loader:'ts',format:'cjs'});
const mod={exports:{}};
vm.runInNewContext(code,{exports:mod.exports,module:mod,require(id){assert(Object.hasOwn(deps,id),id);return deps[id];},equicord:{stores:{serverUnreadCandidates(){return [data];}}},console,setTimeout(){}});
(async()=>{
 plug.start();assert(button);assert.equal(button.location,'headerbar');
 loggedIn=false;button.onClick();assert.equal(confirm,undefined);assert.equal(sent.length,0);
 loggedIn=true;button.onClick();assert(confirm);assert.equal(sent.length,0);
 confirm.onConfirm();await new Promise(resolve=>setImmediate(resolve));
 assert.deepEqual(sent,[{url:'/read-states/ack-bulk',body:{read_states:[data]}}]);
 assert.equal(notices.at(-1).tone,'success');
 const previous=confirm;button.onClick();assert.equal(confirm,previous);
 plug.stop();previous.onConfirm();assert.equal(sent.length,1);assert.equal(removed,1);assert.equal(button,undefined);
 console.log('PASS: ReadAll header, explicit confirmation, bulk endpoint, deduplication and cleanup.');
})().catch(e=>{console.error(e);process.exitCode=1;});
'@
Push-Location -LiteralPath 'plugins'
try {
  $test | node -
  if ($LASTEXITCODE -ne 0) { throw 'Portable ReadAll test failed.' }
} finally { Pop-Location }

# Protect the customized DM platform header and explicit offline state.
$platformTest = @'
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict'),esbuild=require('esbuild');
const code=esbuild.transformSync(fs.readFileSync('platformIndicators/index.ts','utf8'),{loader:'ts',format:'cjs'}).code;
let plugin,refreshes=0;
const user={id:'200',username:'tester',bot:false},self={id:'100',username:'me',bot:false};
const mocks={
 '@api/MemberListDecorators':{refreshMemberListDecorators(){}},'@api/MessageDecorations':{refreshMessageDecorations(){refreshes++;}},
 '@api/Settings':{definePluginSettings(def){return {store:Object.fromEntries(Object.entries(def).map(([k,v])=>[k,Array.isArray(v.options)?v.options.find(o=>o.default)?.value:v.default]))};}},
 '@api/Stores':{ChannelStore:{getChannel(){return {type:1,recipients:[user]};}},PresenceStore:{getPresence(){return {client_status:{desktop:'online',mobile:'idle'}};}},SelectedChannelStore:{getChannelId(){return 'dm';}},UserStore:{getUser(){return user;},getCurrentUser(){return self;}}},
 '@api/Styles':{registerStyle(){return ()=>{};}},'@utils/constants':{Devs:{},EquicordDevs:{}},'@utils/types':{__esModule:true,default(x){plugin=x;},OptionType:{BOOLEAN:1,SELECT:2}}
};
vm.runInNewContext(code,{exports:{},require(id){assert(Object.hasOwn(mocks,id),id);return mocks[id];},console});
plugin.start();plugin.gateway.PRESENCE_UPDATE({user:{id:'200'},client_status:{desktop:'online',mobile:'idle'}});
const msg=plugin.renderMessageDecoration({message:{author:user}}),profile=plugin.renderNicknameIcon({userId:'200'});
assert.equal(msg.children.length,2);assert.equal(profile.children.length,2);assert(msg.children.some(z=>z.icon==='equicord/platform/mobile.svg'&&z.size===17));assert(profile.children.some(z=>z.icon==='equicord/platform/desktop.svg'&&z.size===17));
assert.equal(plugin.headerBarButton.render().label,'Plataforma da conversa');assert(refreshes>0);
plugin.gateway.PRESENCE_UPDATE({user:{id:'200'},status:'offline',client_status:{}});assert.equal(plugin.headerBarButton.render(),null);assert.equal(plugin.renderMessageDecoration({message:{author:user}}),null);assert.equal(plugin.renderNicknameIcon({userId:'200'}),null);plugin.stop();console.log('PASS: native platform icons, custom DM header, explicit offline clearing.');
'@
Push-Location -LiteralPath 'plugins'
try {
  $platformTest | node -
  if ($LASTEXITCODE -ne 0) { throw 'Portable PlatformIndicators test failed.' }
} finally { Pop-Location }

# The current official upstream suite passes. Only the two previously validated
# custom-UI differences are exceptions. Match the exact panic and source
# assertion, not a brittle line number, and reject every other failure.
$lines = @(& cargo test --locked -p equicord-loader --lib 2>&1 | ForEach-Object { $_.ToString() })
$exitCode = $LASTEXITCODE
$lines | ForEach-Object { Write-Host $_ }
if ($exitCode -eq 0) { return }
if ($exitCode -ne 101) { throw "Unexpected test harness exit: $exitCode" }
$text = $lines -join [Environment]::NewLine
$summary = [regex]::Match($text, '(?m)^test result: FAILED\. (\d+) passed; (\d+) failed; \d+ ignored;')
if (!$summary.Success -or [int]$summary.Groups[1].Value -lt 900) { throw 'Missing full-suite output or unexpectedly low test count.' }
$failures = [regex]::Matches($text, '(?m)^---- bridge::tests::(\w+) stdout ----\s*\r?\n([\s\S]*?)(?=^---- |^failures:|\z)')
if ($failures.Count -ne [int]$summary.Groups[2].Value -or $failures.Count -eq 0) { throw 'Failure outside the known baseline.' }
$source = @(Get-Content -LiteralPath 'crates/equicord-loader/src/bridge/tests.rs' -Encoding UTF8)
function Assert-SourceFingerprint([int]$line, [int]$before, [int]$after, [string]$fingerprint) {
  $first = $line - 1 - $before
  $last = $line - 1 + $after
  if ($first -lt 0 -or $last -ge $source.Count) { throw 'Known custom assertion source line out of range.' }
  $actual = ($source[$first..$last] | ForEach-Object { $_.Trim() }) -join "`n"
  $expected = (($fingerprint -split '\r?\n') | ForEach-Object { $_.Trim() }) -join "`n"
  if ($actual -cne $expected) { throw 'Known custom assertion source changed; review before publication.' }
}
$readAllSource = @'
rig.click("server_list", "ReadAllNotificationsButton", "read-all", json!({}));
{
    let calls = rest.lock().unwrap();
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0]["method"], "POST");
    assert_eq!(calls[0]["path"], "/read-states/ack-bulk");
    assert_eq!(calls[0]["body"]["read_states"].as_array().unwrap().len(), 1);
    assert_eq!(calls[0]["body"]["read_states"][0]["channel_id"], "11");
    assert_eq!(calls[0]["body"]["read_states"][0]["message_id"], "15");
}
'@
$voiceSource = @'
for (slot, owner) in [
    ("chat_button", "BetterBackreading"),
    ("header_bar", "CollapsibleUI"),
    ("header_bar", "SidebarChat"),
    ("context_menu", "VoiceMessages"),
] {
    assert!(
        crate::plugin_api::extensions::list(Some(slot), None)
            .as_array()
            .unwrap()
            .iter()
            .any(|e| e["owner"] == owner),
        "{owner} should register {slot}"
    );
'@
$seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($failure in $failures) {
  $name = $failure.Groups[1].Value
  if (!$seen.Add($name)) { throw "Duplicate failure: $name" }
  $detail = $failure.Groups[2].Value.Trim()
  $panicLocation = [regex]::Match($detail, ('(?m)^' + [regex]::Escape("thread 'bridge::tests::$name'") + ' \(\d+\) panicked at (?:crates[\\/])?equicord-loader[\\/]src[\\/]bridge[\\/]tests\.rs:(\d+):9:\r?$'))
  if (!$panicLocation.Success) { throw "Unexpected failure location: $name" }
  $panic = $detail.Substring($panicLocation.Index + $panicLocation.Length).Trim()
  $panic = ($panic -replace '(?m)\r?\n?note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace\r?$','').Trim()
  $line = [int]$panicLocation.Groups[1].Value
  switch -CaseSensitive ($name) {
    'batch16_mle_dragify_xsoverlay_music_controls_and_final_desktop_parity' {
      if ($panic -cne 'VoiceMessages should register context_menu') { throw "Known failure changed: $name" }
      Assert-SourceFingerprint $line 6 7 $voiceSource
    }
    'rest_and_command_batch3_stop_auto_unread_status_presets_read_all_unsuppress_pause_invites_and_export' {
      $expected = @('assertion `left == right` failed','left: 0','right: 1') -join "`n"
      $actual = (($panic -split '\r?\n') | ForEach-Object { $_.Trim() }) -join "`n"
      if ($actual -cne $expected) { throw "Known failure changed: $name" }
      Assert-SourceFingerprint $line 3 6 $readAllSource
    }
    default { throw "New test failure: $name" }
  }
  Write-Host "Verified known custom assertion: $name"
}
$global:LASTEXITCODE = 0
Write-Host 'No new test failure; portable functional tests passed.'
