import { downloadArtifact } from '@electron/get'
import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync, mkdirSync, cpSync, readdirSync, rmSync } from 'node:fs'
import { join } from 'node:path'
import pngToIco from 'png-to-ico'
import { NtExecutable, NtExecutableResource, Resource, Data } from 'resedit'

const { version } = JSON.parse(readFileSync('package.json'))
const zip = await downloadArtifact({
  artifactName: 'electron',
  platform: 'win32',
  arch: 'x64',
  version: '45.7.0',
})
const windows = process.platform === 'win32'
const dir = 'dist/win'
rmSync(dir, { recursive: true, force: true })
mkdirSync(dir, { recursive: true })
if (windows) execFileSync('tar', ['-xf', zip, '-C', dir])
else execFileSync('unzip', ['-q', zip, '-d', dir])
const icon = await pngToIco('dist/icon.png')
writeFileSync('dist/icon.ico', icon)
const exe = NtExecutable.from(readFileSync(dir + '/electron.exe'), { ignoreCert: true })
const res = NtExecutableResource.from(exe)
for (const group of Resource.IconGroupEntry.fromEntries(res.entries)) {
  Resource.IconGroupEntry.replaceIconsForResource(
    res.entries,
    group.id,
    group.lang,
    Data.IconFile.from(icon).icons.map((item) => item.data),
  )
}
for (const info of Resource.VersionInfo.fromEntries(res.entries)) {
  info.setFileVersion(...version.split('.').map(Number), 0, 1033)
  info.setProductVersion(...version.split('.').map(Number), 0, 1033)
  info.setStringValues(
    { lang: 1033, codepage: 1200 },
    {
      FileDescription: 'Порядок',
      ProductName: 'Порядок',
      OriginalFilename: 'Poryadok.exe',
      InternalName: 'Poryadok',
      CompanyName: 'Kerysfel',
    },
  )
  info.outputToResourceEntries(res.entries)
}
res.outputResource(exe)
writeFileSync(dir + '/Poryadok.exe', Buffer.from(exe.generate()))
rmSync(dir + '/electron.exe')
rmSync(dir + '/resources/default_app.asar', { force: true })
const app = dir + '/resources/app'
mkdirSync(app, { recursive: true })
writeFileSync(
  app + '/package.json',
  JSON.stringify({ name: 'Poryadok', productName: 'Порядок', version, main: 'main.cjs' }),
)
for (const file of ['main.cjs', 'preload.cjs']) cpSync('windows/' + file, app + '/' + file)
cpSync('dist/www', app + '/www', { recursive: true })
cpSync('dist/icon.ico', app + '/icon.ico')
function uninstall(subdir = '') {
  const lines = []
  for (const entry of readdirSync(join(dir, subdir), { withFileTypes: true })) {
    const name = join(subdir, entry.name)
    if (entry.isDirectory()) lines.push(...uninstall(name))
    lines.push((entry.isDirectory() ? 'RMDir' : 'Delete') + ' "$INSTDIR\\' + name.replaceAll('/', '\\') + '"')
  }
  return lines
}
writeFileSync('dist/uninstall.nsh', uninstall().join('\n') + '\n')
const flag = windows ? '/' : '-'
execFileSync(
  'makensis',
  [flag + 'INPUTCHARSET', 'UTF8', flag + 'DAPP_VERSION=' + version, 'windows/setup.nsi'],
  {
    stdio: 'inherit',
  },
)
