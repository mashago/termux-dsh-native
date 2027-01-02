#!/usr/bin/env node
// Check npm for new dsh RC/stable releases, probe them with the default
// rewrite set, and open one deduplicated issue per version.
import { spawnSync } from 'node:child_process'
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs'
import { createRequire } from 'node:module'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const project = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')

function run(command, args, options = {}) {
  return spawnSync(command, args, {
    encoding: 'utf8',
    maxBuffer: 16 * 1024 * 1024,
    timeout: 120000,
    ...options,
  })
}

function mustRun(command, args, options = {}) {
  const result = run(command, args, options)
  if (result.error) throw result.error
  if (result.status !== 0) {
    const detail = (result.stderr || result.stdout || '').trim()
    throw new Error(`${command} ${args.join(' ')} failed (${result.status})${detail ? `: ${detail}` : ''}`)
  }
  return result.stdout
}

export function loadSemver() {
  const require = createRequire(
    path.resolve(process.execPath, '../../lib/node_modules/npm/package.json'),
  )
  return require('semver')
}

export function selectCandidates(versions, supported, semver) {
  const supportedSet = new Set(supported)
  const valid = supported.filter(version => semver.valid(version))
  if (valid.length === 0) throw new Error('no valid supported dsh versions found')
  const maxSupported = valid.sort(semver.rcompare)[0]
  const candidates = []
  for (const version of versions) {
    if (typeof version !== 'string' || supportedSet.has(version)) continue
    const parsed = semver.parse(version)
    if (!parsed) continue
    if (parsed.prerelease.length > 0 && parsed.prerelease[0] !== 'rc') continue
    if (semver.gt(version, maxSupported)) candidates.push({ version, maxSupported })
  }
  candidates.sort((a, b) => semver.compare(a.version, b.version))
  return candidates
}

function readSupported() {
  const dir = path.join(project, 'rewrites', 'sets')
  const versions = new Set()
  for (const name of readdirSync(dir)) {
    const file = path.join(dir, name, 'manifest.json')
    if (!existsSync(file)) continue
    const manifest = JSON.parse(readFileSync(file, 'utf8'))
    for (const version of manifest.versions ?? []) versions.add(version)
  }
  return [...versions]
}

function npmVersions() {
  const raw = mustRun('npm', ['view', '@deepseek-ai/dsh', 'versions', '--json'])
  const parsed = JSON.parse(raw)
  return Array.isArray(parsed) ? parsed : [parsed]
}

function npmEngines(version) {
  const result = run('npm', ['view', `@deepseek-ai/dsh@${version}`, 'engines.node', '--json'])
  if (result.status !== 0) return undefined
  try {
    return JSON.parse(result.stdout)
  } catch {
    return result.stdout.trim() || undefined
  }
}

function unpackTarball(packsDir, version, name, destination) {
  mkdirSync(destination, { recursive: true })
  mustRun('tar', [
    '-xzf', path.join(packsDir, `deepseek-ai-${name}-${version}.tgz`),
    '-C', destination, '--strip-components=1',
  ])
}

export function probeVersion(version) {
  const oldLayout = version.startsWith('0.2.2-')
  const packageNames = oldLayout
    ? ['dsh', 'dsh-client-connection', 'dsh-attachment-local']
    : ['dsh', 'dsh-web-app', 'dsh-host-authentication-token', 'dsh-attachment-local']
  const tmp = mkdtempSync(path.join(tmpdir(), 'termux-dsh-upstream-'))
  try {
    const packsDir = path.join(tmp, 'packs')
    mkdirSync(packsDir, { recursive: true })
    for (const name of packageNames) {
      mustRun('npm', [
        'pack', '--ignore-scripts', '--silent', '--pack-destination', packsDir,
        `@deepseek-ai/${name}@${version}`,
      ], { cwd: project })
    }
    const layouts = oldLayout ? ['old'] : ['nested', 'hoisted']
    const results = []
    for (const layout of layouts) {
      const root = path.join(tmp, `root-${layout}`)
      const modules = path.join(root, 'work', 'node_modules', '@deepseek-ai')
      mkdirSync(modules, { recursive: true })
      unpackTarball(packsDir, version, 'dsh', path.join(modules, 'dsh'))
      unpackTarball(packsDir, version, 'dsh-attachment-local', path.join(modules, 'dsh-attachment-local'))
      if (oldLayout) {
        unpackTarball(packsDir, version, 'dsh-client-connection', path.join(modules, 'dsh-client-connection'))
      } else {
        unpackTarball(packsDir, version, 'dsh-web-app', path.join(modules, 'dsh-web-app'))
        if (layout === 'nested') {
          unpackTarball(packsDir, version, 'dsh-host-authentication-token',
            path.join(modules, 'dsh-web-app', 'node_modules', '@deepseek-ai', 'dsh-host-authentication-token'))
        } else {
          unpackTarball(packsDir, version, 'dsh-host-authentication-token',
            path.join(modules, 'dsh-host-authentication-token'))
        }
      }
      const result = run(process.execPath, [
        path.join(project, 'rewrites', 'apply-rewrites.mjs'), root, '--dry-run',
      ], {
        cwd: project,
        env: { ...process.env, DSH_REWRITE_FALLBACK: '1' },
      })
      results.push({
        layout,
        ok: result.error === undefined && result.status === 0,
        output: [result.stdout, result.stderr, result.error?.message].filter(Boolean).join('\n').trim(),
      })
    }
    return { ok: results.every(result => result.ok), layouts: results }
  } catch (error) {
    return { ok: false, layouts: [], error: error.message }
  } finally {
    rmSync(tmp, { recursive: true, force: true })
  }
}

export function issueTitle(version) {
  return `Upstream dsh ${version} compatibility check`
}

function truncate(text, max = 6000) {
  return text.length > max ? `${text.slice(0, max)}\n...[truncated]` : text
}

export function issueBody(version, maxSupported, engines, probe) {
  const lines = [
    `npm has a new \`@deepseek-ai/dsh\` release candidate or stable version: \`${version}\`.`,
    '',
    `- Current highest supported version: \`${maxSupported}\``,
    `- npm \`engines.node\`: ${engines ? `\`${engines}\`` : 'unknown'}`,
    '',
    '## Compatibility probe',
    '',
    'The default rewrite set was dry-run against the real npm packages with `DSH_REWRITE_FALLBACK=1`.',
    '',
  ]
  if (probe.error) lines.push('```text', truncate(probe.error), '```', '')
  for (const result of probe.layouts) {
    lines.push(`- **${result.layout}**: ${result.ok ? 'PASS' : 'FAIL'}`)
    if (!result.ok) lines.push('', '```text', truncate(result.output || 'no output'), '```', '')
  }
  if (probe.layouts.length === 0 && !probe.error) lines.push('No probe results.')
  lines.push(
    '',
    'This issue was opened automatically by `.github/workflows/upstream.yml`.',
    'Add a rewrite set if appropriate, or investigate the probe output and update the compatibility status.',
  )
  return lines.join('\n')
}

function existingIssueTitles(repo) {
  const raw = mustRun('gh', [
    'issue', 'list', '--repo', repo, '--state', 'all', '--limit', '1000', '--json', 'title',
  ], { env: process.env })
  return new Set(JSON.parse(raw).map(issue => issue.title))
}

function createIssue(repo, title, body) {
  return mustRun('gh', [
    'issue', 'create', '--repo', repo, '--title', title, '--body', body,
  ], { env: process.env }).trim()
}

function main() {
  const dryRun = process.argv.includes('--dry-run')
  const semver = loadSemver()
  const supported = readSupported()
  const candidates = selectCandidates(npmVersions(), supported, semver)
  if (candidates.length === 0) {
    console.log(`No new RC/stable @deepseek-ai/dsh versions beyond the supported set (${supported.join(', ')}).`)
    return
  }
  const repo = process.env.GITHUB_REPOSITORY
  if (!dryRun && !repo) throw new Error('GITHUB_REPOSITORY is required unless --dry-run is used')
  const existing = dryRun ? new Set() : existingIssueTitles(repo)
  for (const { version, maxSupported } of candidates) {
    const title = issueTitle(version)
    if (existing.has(title)) {
      console.log(`Issue already exists: ${title}`)
      continue
    }
    const probe = probeVersion(version)
    const body = issueBody(version, maxSupported, npmEngines(version), probe)
    if (dryRun) {
      console.log(`\n=== ${title} ===\n${body}`)
    } else {
      console.log(`Created: ${createIssue(repo, title, body)}`)
      existing.add(title)
    }
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main()
}
