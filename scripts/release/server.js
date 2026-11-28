'use strict'

const fs = require('node:fs')
const fsp = require('node:fs/promises')
const http = require('node:http')
const path = require('node:path')

const appRoot = path.join(__dirname, 'app')
const mimeTypes = {
  '.css': 'text/css; charset=utf-8',
  '.html': 'text/html; charset=utf-8',
  '.ico': 'image/x-icon',
  '.jpeg': 'image/jpeg',
  '.jpg': 'image/jpeg',
  '.js': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.mp3': 'audio/mpeg',
  '.png': 'image/png',
  '.svg': 'image/svg+xml',
  '.wav': 'audio/wav',
  '.webmanifest': 'application/manifest+json',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
}

function readOption(name, fallback) {
  const prefix = `--${name}=`
  const args = process.argv.slice(2)
  const argument = args.find((value) => value.startsWith(prefix))
  if (argument) {
    return argument.slice(prefix.length)
  }
  const optionIndex = args.indexOf(`--${name}`)
  if (optionIndex >= 0 && args[optionIndex + 1]) {
    return args[optionIndex + 1]
  }
  return fallback
}

function parseRange(rangeHeader, size) {
  if (!rangeHeader || !rangeHeader.startsWith('bytes=')) {
    return null
  }

  const [rawStart, rawEnd] = rangeHeader.slice(6).split('-', 2)
  if (rawStart === '' && rawEnd === '') {
    return null
  }

  let start
  let end
  if (rawStart === '') {
    const suffixLength = Number.parseInt(rawEnd, 10)
    if (!Number.isFinite(suffixLength) || suffixLength <= 0) {
      return null
    }
    start = Math.max(size - suffixLength, 0)
    end = size - 1
  } else {
    start = Number.parseInt(rawStart, 10)
    end = rawEnd === '' ? size - 1 : Number.parseInt(rawEnd, 10)
  }

  if (
    !Number.isFinite(start) ||
    !Number.isFinite(end) ||
    start < 0 ||
    start >= size ||
    end < start
  ) {
    return null
  }

  return { start, end: Math.min(end, size - 1) }
}

function sendText(response, statusCode, message) {
  const body = Buffer.from(message, 'utf8')
  response.writeHead(statusCode, {
    'Content-Type': 'text/plain; charset=utf-8',
    'Content-Length': body.length,
    'Cache-Control': 'no-store',
  })
  response.end(body)
}

async function resolveRequestPath(requestUrl) {
  let pathname
  try {
    pathname = decodeURIComponent(new URL(requestUrl, 'http://localhost').pathname)
  } catch {
    return { error: 400 }
  }

  const relativePath = pathname.replace(/^\/+/, '')
  let filePath = path.resolve(appRoot, relativePath)
  const relativeToRoot = path.relative(appRoot, filePath)
  if (relativeToRoot.startsWith('..') || path.isAbsolute(relativeToRoot)) {
    return { error: 403 }
  }

  if (pathname.endsWith('/')) {
    filePath = path.join(filePath, 'index.html')
  }

  return { filePath, pathname }
}

const server = http.createServer(async (request, response) => {
  if (request.method !== 'GET' && request.method !== 'HEAD') {
    sendText(response, 405, 'Method Not Allowed')
    return
  }

  const resolved = await resolveRequestPath(request.url || '/')
  if (resolved.error) {
    sendText(response, resolved.error, http.STATUS_CODES[resolved.error] || 'Request Error')
    return
  }

  let filePath = resolved.filePath
  let stats
  try {
    stats = await fsp.stat(filePath)
    if (stats.isDirectory()) {
      filePath = path.join(filePath, 'index.html')
      stats = await fsp.stat(filePath)
    }
  } catch {
    if (path.extname(resolved.pathname) === '') {
      filePath = path.join(appRoot, 'index.html')
      stats = await fsp.stat(filePath)
    } else {
      sendText(response, 404, 'Not Found')
      return
    }
  }

  const extension = path.extname(filePath).toLowerCase()
  const contentType = mimeTypes[extension] || 'application/octet-stream'
  const isHashedAsset = filePath.includes(`${path.sep}assets${path.sep}`)
  const headers = {
    'Content-Type': contentType,
    'Accept-Ranges': 'bytes',
    'Cache-Control': isHashedAsset ? 'public, max-age=31536000, immutable' : 'no-cache',
    'X-Content-Type-Options': 'nosniff',
  }

  const requestedRange = parseRange(request.headers.range, stats.size)
  if (requestedRange) {
    headers['Content-Length'] = requestedRange.end - requestedRange.start + 1
    headers['Content-Range'] = `bytes ${requestedRange.start}-${requestedRange.end}/${stats.size}`
    response.writeHead(206, headers)
    if (request.method === 'HEAD') {
      response.end()
    } else {
      fs.createReadStream(filePath, requestedRange).pipe(response)
    }
    return
  }

  headers['Content-Length'] = stats.size
  response.writeHead(200, headers)
  if (request.method === 'HEAD') {
    response.end()
  } else {
    fs.createReadStream(filePath).pipe(response)
  }
})

const host = readOption('host', '127.0.0.1')
const port = Number.parseInt(readOption('port', '5173'), 10)

if (!Number.isInteger(port) || port < 1 || port > 65535) {
  console.error(`Invalid port: ${port}`)
  process.exit(1)
}

server.on('error', (error) => {
  console.error(`Unable to start local server: ${error.message}`)
  process.exit(1)
})

server.listen(port, host, () => {
  console.log(`Local server ready: http://${host}:${port}/`)
})

function shutdown() {
  server.close(() => process.exit(0))
}

process.on('SIGINT', shutdown)
process.on('SIGTERM', shutdown)
