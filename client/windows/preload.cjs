const { contextBridge, ipcRenderer } = require('electron')
contextBridge.exposeInMainWorld('planner', {
  send: (name, data) => ipcRenderer.invoke('planner', name, data),
})
