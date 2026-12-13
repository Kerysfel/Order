import { build } from 'esbuild'
import { readFile, writeFile, mkdir, copyFile, readdir } from 'node:fs/promises'
import { createHash } from 'node:crypto'
import sharp from 'sharp'

await mkdir('dist/www', { recursive: true })
const svg = await readFile('static/icon.svg', 'utf8')
const square = svg.replace(/<rect x="82".*?\/>/, '<rect width="1024" height="1024" fill="url(#sky)"/>')
for (const n of [180, 192, 512])
  await sharp(Buffer.from(square))
    .resize(n)
    .removeAlpha()
    .png()
    .toFile('dist/www/icon-' + n + '.png')
await sharp(Buffer.from(svg)).resize(256).png().toFile('dist/icon.png')
for (const n of [120, 152, 167, 180, 1024])
  await sharp(Buffer.from(square))
    .resize(n)
    .removeAlpha()
    .png()
    .toFile('dist/apple-' + n + '.png')
await build({
  entryPoints: ['src/App.tsx'],
  bundle: true,
  minify: true,
  legalComments: 'inline',
  outfile: 'dist/www/app.js',
  target: ['safari16', 'chrome105'],
  define: { 'process.env.NODE_ENV': '"production"' },
})
for (const name of ['index.html', 'manifest.webmanifest'])
  await copyFile('static/' + name, 'dist/www/' + name)
const licenses = []
for (const pkg of ['react', 'react-dom', 'scheduler', 'idb', 'zod', 'lucide-react']) {
  const dir = 'node_modules/' + pkg
  const name = (await readdir(dir)).find((f) => /^licen[cs]e/i.test(f))
  licenses.push(pkg + '\n' + (await readFile(dir + '/' + name, 'utf8')))
}
await writeFile('dist/www/THIRD_PARTY.txt', licenses.join('\n\n'))
const hash = createHash('sha256')
for (const item of (await readdir('dist/www')).sort())
  if (item !== 'sw.js') hash.update(await readFile('dist/www/' + item))
await writeFile(
  'dist/www/sw.js',
  (await readFile('static/sw.js', 'utf8')).replace('__REVISION__', hash.digest('hex').slice(0, 16)),
)
