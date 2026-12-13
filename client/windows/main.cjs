const { app, BrowserWindow, ipcMain, Notification, Menu, Tray, clipboard } = require('electron')
const path = require('node:path')
const { pathToFileURL } = require('node:url')

const index = path.join(__dirname, 'www', 'index.html')
const icon = path.join(__dirname, 'icon.ico')
let main, tray, timer
let alarms = []
let quitting = false
function show() {
  if (main.isMinimized()) main.restore()
  main.show()
  main.focus()
}
function check() {
  clearTimeout(timer)
  while (alarms.length && alarms[0].at <= Date.now()) {
    const item = alarms.shift()
    const alert = new Notification({ title: item.title, body: 'Напоминание о задаче', icon })
    alert.on('click', show)
    alert.show()
  }
  if (alarms.length) timer = setTimeout(check, Math.min(60000, alarms[0].at - Date.now()))
}
function start() {
  app.setAppUserModelId('io.github.kerysfel.poryadok')
  Menu.setApplicationMenu(null)
  main = new BrowserWindow({
    width: 1080,
    height: 760,
    minWidth: 790,
    minHeight: 610,
    title: 'Порядок',
    icon,
    backgroundColor: '#F5F7FB',
    show: false,
    webPreferences: {
      preload: path.join(__dirname, 'preload.cjs'),
      sandbox: true,
      contextIsolation: true,
      nodeIntegration: false,
    },
  })
  main.webContents.setWindowOpenHandler(() => ({ action: 'deny' }))
  main.webContents.on('will-navigate', (e) => e.preventDefault())
  main.webContents.session.setPermissionRequestHandler((_contents, _permission, callback) => callback(false))
  main.webContents.session.on('will-download', (_e, item) => {
    item.setSaveDialogOptions({
      title: 'Сохранить резервную копию',
      defaultPath: item.getFilename(),
      filters: [{ name: 'JSON', extensions: ['json'] }],
    })
  })
  ipcMain.handle('planner', (event, name, data) => {
    if (
      event.senderFrame !== main.webContents.mainFrame ||
      event.senderFrame.url !== pathToFileURL(index).href
    )
      return 'error'
    if (name === 'copy') clipboard.writeText(data)
    if (name === 'permission') return Notification.isSupported() ? 'ok' : 'denied'
    if (name === 'reminders') {
      alarms = JSON.parse(data)
      check()
    }
    return 'ok'
  })
  main.on('close', (e) => {
    if (quitting || !alarms.length) return
    e.preventDefault()
    if (!tray) {
      tray = new Tray(icon)
      tray.setToolTip('Порядок')
      tray.setContextMenu(
        Menu.buildFromTemplate([
          { label: 'Открыть', click: show },
          { label: 'Выйти', click: () => app.quit() },
        ]),
      )
      tray.on('click', show)
    }
    main.hide()
  })
  main.once('ready-to-show', show)
  main.loadFile(index)
}
if (!app.requestSingleInstanceLock()) app.quit()
else {
  app.on('second-instance', () => {
    if (main) show()
  })
  app.on('before-quit', () => {
    quitting = true
  })
  app.on('window-all-closed', () => app.quit())
  app.whenReady().then(start)
}
