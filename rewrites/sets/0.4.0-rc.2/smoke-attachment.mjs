// On a Termux install, run with the installed glibc Node and link shim (see NOTES.md).
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { homedir } from 'node:os'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'

const root = process.env.DSH_ROOT || join(homedir(), '.local/opt/dsh')
const modules = join(root, 'work/node_modules/@deepseek-ai')
const { commitPreparedImageFile } = await import(pathToFileURL(join(modules, 'dsh-attachment-local/lib/index.js')))
const data = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=', 'base64')
const hash = createHash('sha256').update(data).digest('hex')
const ref = { attachmentId: `sha256:${hash}`, bytes: data.length, mediaType: 'image/png', width: 1, height: 1 }
const home = await mkdtemp(join(root, 'tmp/attachment-smoke-'))
try {
  const dir = join(home, 'attachments/v1')
  // Exercise both first publication and the verified existing-object path.
  for (let i = 0; i < 2; i++) {
    await commitPreparedImageFile(dir, { ref, data })
    assert.deepEqual(await readFile(join(dir, 'objects', hash.slice(0, 2), hash)), data)
  }
  console.log('PASS attachment publish and deduplication')
} finally {
  await rm(home, { recursive: true, force: true })
}
