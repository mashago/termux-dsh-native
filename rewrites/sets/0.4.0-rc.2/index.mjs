// The attachment store still syncs parents up to /, including /data/data.
// The same fixed-token rewrite now lives in the separate Token Provider.
import { createRequire } from 'node:module'
import { join, dirname } from 'node:path'
import { rewrites as previous } from '../0.2.2-rc.2/index.mjs'

export const rewrites = previous.map(rewrite => rewrite.id !== 'fixed-token' ? rewrite : {
  ...rewrite,
  resolveFile(modules) {
    const dshRequire = createRequire(join(modules, 'dsh/package.json'))
    const webRequire = createRequire(dshRequire.resolve('@deepseek-ai/dsh-web-app/package.json'))
    return join(dirname(webRequire.resolve('@deepseek-ai/dsh-host-authentication-token/package.json')), 'lib/index.js')
  },
})
