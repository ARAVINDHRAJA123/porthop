'use strict';
const { contextBridge, ipcRenderer, webUtils } = require('electron');
const calls = ['state', 'refresh', 'switch', 'album:rows', 'pick:folder', 'pick:files', 'drives', 'space', 'defaults', 'reveal', 'copy',
  'export:start', 'export:stop', 'files:open', 'files:list', 'files:upload', 'files:download', 'files:mkdir', 'files:stop', 'power',
  'backup:list', 'backup:folder', 'backup:start', 'backup:restore', 'backup:stop', 'backup:preflight', 'backup:encrypt', 'backup:check', 'data:open', 'data:rows', 'data:save', 'data:extract', 'thumb', 'adb:setup', 'folders:copy', 'album:months', 'destinations', 'dest:remember', 'drive:folders', 'drive:eject', 'licences', 'github', 'appearance', 'export:facts', 'presets:list', 'presets:save', 'presets:delete', 'wifi', 'data:page', 'store', 'update:check', 'update:auto', 'update:open', 'presets:setAuto', 'presets:auto', 'notify', 'data:pdf', 'data:allChats', 'data:standard', 'data:extractAll', 'backup:auto', 'backup:autoDue', 'adb:wireless',
  'spy:sources', 'spy:download', 'spy:add', 'spy:backup', 'spy:check', 'spy:save', 'report:phone', 'apps:list', 'apps:install', 'apps:remove',
  'music:list', 'music:copy', 'music:send', 'music:stop', 'screen:start', 'screen:restart', 'screen:stop', 'screen:shot', 'screen:tap', 'screen:swipe',
  'screen:key', 'screen:save', 'hop:android', 'android:removeCopied', 'backup:wifi', 'update:install', 'music:saveTone', 'open:link',
  'pro:status', 'pro:enter', 'pro:remove', 'pro:buy', 'help:faq', 'diag:copy', 'vault:status', 'vault:choose', 'vault:backup', 'vault:stop', 'vault:auto',
  'vault:autoDue', 'vault:forget', 'vault:verify', 'vault:entries', 'vault:thumb', 'vault:reveal', 'vault:export', 'tune:load', 'tune:measure', 'tune:saveAfter', 'tune:apply', 'tune:undo',
  'export:count', 'export:undo', 'presets:rename', 'presets:move', 'backup:trash', 'backup:sizes', 'files:peek', 'spy:stop', 'releases',
  'wipe:load', 'wipe:read', 'wipe:tick', 'wipe:target', 'wipe:over', 'wipe:save'];
const events = ['state', 'export:progress', 'files:progress', 'backup:progress', 'backup:waiting', 'screen:data', 'screen:end', 'apps:progress', 'music:progress', 'update:status', 'vault:progress', 'tune:progress', 'drives'];
contextBridge.exposeInMainWorld('bridge', {
  call: (name, arg) => (calls.includes(name) ? ipcRenderer.invoke(name, arg) : Promise.reject(new Error('unknown call'))),
  // Returns a function that removes the listener again.
  on: (name, fn) => {
    if (!events.includes(name)) return () => {};
    const listener = (_e, payload) => fn(payload);
    ipcRenderer.on(name, listener);
    return () => ipcRenderer.removeListener(name, listener);
  },
  pathOf: (file) => webUtils.getPathForFile(file),
  test: (process.argv.find((a) => a.startsWith('--porthop-ui-test=')) || '').slice('--porthop-ui-test='.length),
});
