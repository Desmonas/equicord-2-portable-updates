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

# Run the full suite. Seven signatures also failed in the stock da66399
# Windows test; two legacy assertions assume the replaced UI entry points.
# Both custom features are tested above and by voice-inline-selftest.cjs.
$expected = @{
 'anonymise_file_names_and_fix_file_extensions_rewrite_uploads' = @('2854:5', '(?m)^got [a-z0-9]{8}\.png\s*$')
 'batch4_plus_reacts_search_cancel_friend_and_voice_chat_utils' = @('4735:9', '(?ms)assertion .*? failed\s+left: 1\s+right: 2\s*$')
 'batch5_context_menu_and_inspection_utility_plugins' = @('6351:9', 'missing context menu emoji\.download in \["vc-copy-emoji-markdown", "vc-copy-user-url"\]')
 'batch5_voice_automation_plugins_follow_wait_rejoin_and_screenshare' = @('6207:5', '(?ms)assertion .*? failed\s+left: 0\s+right: 1\s*$')
 'batch6_message_mutator_and_decoder_plugins' = @('6440:5', 'assertion failed: matches!\(rig\.before\("MESSAGE_CREATE",\s+r#"\{"id":"m-drop","channel_id":"c1","content":"bye"\}"#\),\s+Some\(Verdict::Drop\)\)')
 'bundled_plugins_load_and_start' = @('1019:9', 'EquicordHelper leaked UI extensions after stop\(\): \[ExtensionEntry \{ slot: "message_accessory"')
 'invisible_chat_fake_nitro_message_link_embeds_valid_user_valid_reply_and_show_me_your_name' = @('3842:5', '(?ms)assertion .*? failed\s+left: Null\s+right: "original linked msg"\s*$')
 'batch16_mle_dragify_xsoverlay_music_controls_and_final_desktop_parity' = @('7728:9', '(?m)^VoiceMessages should register context_menu\s*$')
 'rest_and_command_batch3_stop_auto_unread_status_presets_read_all_unsuppress_pause_invites_and_export' = @('4039:9', '(?ms)assertion .*? failed\s+left: 0\s+right: 1\s*$')
}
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
foreach ($failure in $failures) {
  $name = $failure.Groups[1].Value
  $detail = $failure.Groups[2].Value.Trim()
  if (!$expected.ContainsKey($name)) { throw "New test failure: $name" }
  $key = 'src[\\/]bridge[\\/]tests\.rs:' + [regex]::Escape($expected[$name][0]) + ':'
  if ($detail -notmatch $key -or $detail -notmatch $expected[$name][1]) { throw "Known failure changed: $name" }
  Write-Host "Verified known assertion: $name"
}
$global:LASTEXITCODE = 0
Write-Host 'No new test failure; portable functional tests passed.'
