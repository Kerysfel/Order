import { createServer } from 'node:http'
import { readFile } from 'node:fs/promises'
import { basename, extname } from 'node:path'
const types = {
  '.html': 'text/html',
  '.js': 'text/javascript',
  '.css': 'text/css',
  '.png': 'image/png',
  '.webmanifest': 'application/manifest+json',
}
createServer(async (req, res) => {
  const file = basename(req.url) || 'index.html'
  try {
    const body = await readFile('dist/www/' + file)
    res.writeHead(200, { 'Content-Type': types[extname(file)] ?? 'text/plain' }).end(body)
  } catch {
    res.writeHead(404).end()
  }
}).listen(4198, '127.0.0.1')
