import assert from 'node:assert/strict'
import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, sep } from 'node:path'
import test from 'node:test'
import { verifyVercelBuildOutput } from './verify-vercel-build-output.mjs'

async function removeFixturePath(root, ...parts) {
  const target = join(root, ...parts)
  if (!target.startsWith(`${root}${sep}`)) throw new Error('unsafe_test_cleanup_path')
  await rm(target, { recursive: true })
}

async function fixture(t) {
  const prefix = join(tmpdir(), 'kernel-build-output-test-')
  const root = await mkdtemp(prefix)
  t.after(async () => {
    if (!root.startsWith(prefix)) throw new Error('unsafe_test_cleanup_path')
    await rm(root, { recursive: true, force: true })
  })
  const output = join(root, '.vercel', 'output')
  await mkdir(join(output, 'static'), { recursive: true })
  await mkdir(join(root, 'api'), { recursive: true })
  await mkdir(join(root, 'public'), { recursive: true })
  await writeFile(join(output, 'config.json'), JSON.stringify({ version: 3 }))
  for (const route of ['status', 'agent-company']) {
    const name = `${route}.mjs`
    const functionRoot = join(output, 'functions', 'api', `${route}.func`)
    await mkdir(join(functionRoot, 'api'), { recursive: true })
    await writeFile(join(functionRoot, '.vc-config.json'), JSON.stringify({
      runtime: 'nodejs24.x',
      handler: `api/${name}`,
    }))
    const source = `export default function ${route.replace('-', '')}() {}`
    await writeFile(join(root, 'api', name), source)
    await writeFile(join(functionRoot, 'api', name), source)
  }
  for (const page of ['index.html', 'status.html']) {
    const source = `<main>${page}</main>`
    await writeFile(join(root, 'public', page), source)
    await writeFile(join(output, 'static', page), source)
  }
  return { root, output }
}

test('admits a source-matched console and both required functions', async (t) => {
  const { root } = await fixture(t)
  const result = await verifyVercelBuildOutput(root)
  assert.equal(result.ok, true)
  assert.equal(Object.keys(result.functions).length, 2)
  assert.equal(Object.keys(result.pages).length, 2)
})

test('rejects the empty build that previously reached production', async (t) => {
  const { root } = await fixture(t)
  await removeFixturePath(root, '.vercel', 'output', 'functions')
  await assert.rejects(verifyVercelBuildOutput(root), /missing_functions/)
})

test('rejects a missing agent-company function', async (t) => {
  const { root } = await fixture(t)
  await removeFixturePath(root, '.vercel', 'output', 'functions', 'api', 'agent-company.func')
  await assert.rejects(verifyVercelBuildOutput(root), /missing_agent-company_function/)
})

test('rejects a substituted function bundle', async (t) => {
  const { root, output } = await fixture(t)
  await writeFile(join(output, 'functions', 'api', 'status.func', 'api', 'status.mjs'), 'substituted')
  await assert.rejects(verifyVercelBuildOutput(root), /mismatched_status_entry/)
})

test('rejects a missing console page', async (t) => {
  const { root } = await fixture(t)
  await removeFixturePath(root, '.vercel', 'output', 'static', 'index.html')
  await assert.rejects(verifyVercelBuildOutput(root), /missing_index_html_built/)
})
